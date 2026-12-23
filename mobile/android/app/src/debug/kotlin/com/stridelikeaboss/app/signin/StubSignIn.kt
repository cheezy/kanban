package com.stridelikeaboss.app.signin

import android.app.Activity
import android.net.Uri
import com.stridelikeaboss.app.agents.StubAgents
import com.stridelikeaboss.app.agents.StubGoalDetail
import com.stridelikeaboss.app.agents.StubGoalList
import com.stridelikeaboss.app.agents.StubTargetDetail
import com.stridelikeaboss.app.agents.StubTargets
import com.stridelikeaboss.app.boards.StubBoards
import com.stridelikeaboss.app.boards.StubTask
import com.stridelikeaboss.app.capture.StubCapture
import com.stridelikeaboss.app.now.StubDecisions
import com.stridelikeaboss.app.push.NoPushRegistration
import com.stridelikeaboss.app.push.StubNotify
import com.stridelikeaboss.app.review.StubApproval
import com.stridelikeaboss.app.review.StubNoMatch
import com.stridelikeaboss.app.review.StubReview
import com.stridelikeaboss.app.review.StubReviewFile
import com.stridelikeaboss.app.review.StubReviewQueue
import com.stridelikeaboss.app.route.StubPageCheck
import com.stridelikeaboss.app.settings.StubDeviceSession
import com.stridelikeaboss.app.settings.StubSettings
import com.stridelikeaboss.core.auth.ApprovalKey
import com.stridelikeaboss.core.auth.ApprovalKeyMaker
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.AuthorizeBrowser
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.DeviceDetails
import com.stridelikeaboss.core.auth.DeviceSecurity
import com.stridelikeaboss.core.auth.OAuthFlow
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.data.AgentSource
import com.stridelikeaboss.core.data.BoardSource
import com.stridelikeaboss.core.data.CaptureSource
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.GoalDetailSource
import com.stridelikeaboss.core.data.GoalListSource
import com.stridelikeaboss.core.data.PageCheckSource
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewQueueSource
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.TargetDetailSource
import com.stridelikeaboss.core.data.TargetSource
import com.stridelikeaboss.core.data.TaskActionRepository
import com.stridelikeaboss.core.data.TaskActions
import com.stridelikeaboss.core.data.TaskSource
import com.stridelikeaboss.core.network.ApiAppAccess
import com.stridelikeaboss.core.network.ApiShellSummary
import com.stridelikeaboss.core.network.ApiTokenExchange
import com.stridelikeaboss.core.network.ShellSummarySource
import com.stridelikeaboss.core.network.fixtures.FixtureBodies
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.feature.settings.DeviceSignOut
import com.stridelikeaboss.feature.settings.SettingsServices
import com.stridelikeaboss.feature.settings.notify.NotifyServices
import java.time.Clock
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.yield

/**
 * How a debug build launched with the `stride.stubSignIn` extra answers a
 * sign-in, as the iOS app's StubSignIn does: the real flow and view model,
 * with a browser that answers at once or, in [WAITING], never, the shared
 * fixtures for a server, and a store in memory. Nothing leaves the device and
 * nothing is kept.
 */
internal enum class StubSignIn(val mode: String) {
    /** The web allows the device, and the plan includes the app. */
    ALLOW("allow"),

    /** The person presses Cancel on the authorize page. */
    CANCEL("cancel"),

    /** The web allows the device, and the plan does not include the app. */
    LOCKED("locked"),

    /** The token exchange cannot reach the server. */
    OFFLINE("offline"),

    /** The person is still on the authorize page, so the screen stays on Signing in. */
    WAITING("waiting"),

    /** As [ALLOW], with a large change waiting for review, which a tablet may approve and a phone may not. */
    LARGE("large"),

    /** As [ALLOW], with a first approval whose prompt closes without a match. */
    NO_MATCH("nomatch");

    /** The store of the last launch's sign-in, which Settings signs out of. */
    private var signedIn = MemorySignInStore()

    fun services(server: ServerConfig, device: DeviceClass): SignInServices {
        val callbacks = SignInCallbacks(server)
        val api = FixtureStrideApi(
            replacing = if (this == LOCKED) mapOf("getMe" to FixtureBodies.lockedMe()) else emptyMap(),
            unreachable = if (this == OFFLINE) setOf("oauthToken") else emptySet()
        )
        val store = MemorySignInStore()
        signedIn = store
        return SignInServices(
            flow = OAuthFlow(server, callbacks, StubApprovalKeyMaker, ApiTokenExchange(api), store),
            access = ApiAppAccess(api),
            signedIn = store.signedIn,
            security = StubDeviceSecurity,
            browser = StubAuthorizeBrowser(callbacks, answer),
            web = StrideWeb(server),
            device = { DeviceDetails.of(name = DEVICE, deviceClass = device) }
        )
    }

    /** The shell's summary, from the same fixtures as [services]. */
    fun summary(): ShellSummarySource = ApiShellSummary(FixtureStrideApi())

    /** Now's decisions, from the same fixtures as [services]. */
    fun decisions(server: ServerConfig): DecisionSource =
        StubDecisions(FixtureStrideApi(), server.origin, Clock.systemUTC())

    /** The Review queue, from the same fixtures as [services]. */
    fun reviewQueue(server: ServerConfig, device: DeviceClass): ReviewQueueSource =
        StubReviewQueue(FixtureStrideApi(replacing = reviews(device)), server.origin, Clock.systemUTC())

    /** A review, from the same fixtures as [services]. */
    fun review(device: DeviceClass): ReviewSource =
        StubReview(FixtureStrideApi(replacing = reviews(device)), Clock.systemUTC())

    /** The approval's signing, with no prompt and no key: one for each review opened. */
    fun signing(): ApprovalSigning = if (this == NO_MATCH) StubNoMatch() else StubApproval

    /** A review's files, from the same fixtures as [services]. */
    fun reviewFile(): ReviewFileSource = StubReviewFile(FixtureStrideApi(), Clock.systemUTC())

    /** The boards and their columns, from the same fixtures as [services]. */
    fun boards(): BoardSource = StubBoards(FixtureStrideApi(), Clock.systemUTC())

    /** One task, from the same fixtures as [services]. */
    fun task(): TaskSource = StubTask(FixtureStrideApi(), Clock.systemUTC())

    /** The Agents tab's roster, from the same fixtures as [services]. */
    fun agents(): AgentSource = StubAgents(FixtureStrideApi(), Clock.systemUTC())

    /** The Agents tab's targets, from the same fixtures as [services]. */
    fun targets(): TargetSource = StubTargets(FixtureStrideApi(), Clock.systemUTC())

    /** One target, from the same fixtures as [services]. */
    fun target(): TargetDetailSource = StubTargetDetail(FixtureStrideApi(), Clock.systemUTC())

    /** The Agents tab's goals, from the same fixtures as [services]. */
    fun goals(): GoalListSource = StubGoalList(FixtureStrideApi(), Clock.systemUTC())

    /** One goal, from the same fixtures as [services]. */
    fun goal(): GoalDetailSource = StubGoalDetail(FixtureStrideApi(), Clock.systemUTC())

    /** The check a route from outside makes, from the same fixtures as [services]. */
    fun pages(): PageCheckSource = StubPageCheck(FixtureStrideApi())

    /** New task's boards and saves, from the same fixtures as [services]. */
    fun capture(): CaptureSource = StubCapture(FixtureStrideApi())

    /** The notifications prompt, answered as [answer] names, or counted as answered with none. */
    fun notify(answer: String?): NotifyServices = StubNotify.named(answer).services(FixtureStrideApi())

    /** Settings, from the same fixtures as [services], signing out of the same store. */
    fun settings(io: CoroutineDispatcher): SettingsServices = SettingsServices(
        source = StubSettings(FixtureStrideApi(), Clock.systemUTC()),
        signOut = DeviceSignOut(NoPushRegistration, StubDeviceSession { signedIn.signOut() }),
        deviceZone = { "Europe/London" },
        zoneDispatcher = io
    )

    /** Now's moves, replies and attempts, answered from the same fixtures. */
    fun taskActions(): TaskActions = TaskActionRepository.create(FixtureStrideApi())

    /** The review bodies this mode answers [device] with in place of the shared fixtures. */
    private fun reviews(device: DeviceClass): Map<String, String> =
        if (this == LARGE) FixtureBodies.largeReview(approvable = device != DeviceClass.PHONE) else emptyMap()

    /** What the authorize page sends back, or null while the person is still on it. */
    private val answer: String?
        get() = when (this) {
            CANCEL -> "error=access_denied"
            WAITING -> null
            else -> "code=stub-code"
        }

    companion object {
        private const val DEVICE = "Stub device"

        fun named(mode: String?): StubSignIn? = entries.firstOrNull { it.mode == mode }
    }
}

/** Signed in from a save until [signOut] or the process ends; the fixture pair itself is kept nowhere. */
internal class MemorySignInStore : SignInStore {
    private val isSignedIn = MutableStateFlow(false)

    override val signedIn: Flow<Boolean> = isSignedIn

    override suspend fun save(pair: TokenPair) {
        isSignedIn.value = true
    }

    /** Settings' sign-out of the stub. */
    fun signOut() {
        isSignedIn.value = false
    }
}

/**
 * A key that is no key: the fixture server checks nothing against it. It
 * suspends once, as the Keystore's maker does on its own dispatcher, so the
 * authorize page opens after the press has returned, as it does in the app.
 */
internal object StubApprovalKeyMaker : ApprovalKeyMaker {
    override suspend fun makeKey(): ApprovalKey {
        yield()
        return ApprovalKey("stub-approval-public-key")
    }
}

internal object StubDeviceSecurity : DeviceSecurity {
    override fun hasScreenLock(): Boolean = true

    override fun approvalUnlock(): ApprovalUnlock = ApprovalUnlock.BIOMETRIC
}

/**
 * Answers the authorize page at once with [answer], as the web does when the
 * person allows the device or presses Cancel: a callback to the page's own
 * redirect, with its `state`. With no answer the page stays open and nothing
 * comes back.
 */
internal class StubAuthorizeBrowser(private val callbacks: SignInCallbacks, private val answer: String?) :
    AuthorizeBrowser {
    override fun open(activity: Activity, url: String): Boolean {
        if (answer == null) return true
        val page = Uri.parse(url)
        callbacks.receive("${page.getQueryParameter("redirect_uri")}?$answer&state=${page.getQueryParameter("state")}")
        return true
    }
}
