package com.stridelikeaboss.app.signin

import com.stridelikeaboss.core.auth.AuthorizeBrowser
import com.stridelikeaboss.core.auth.DeviceDetails
import com.stridelikeaboss.core.auth.DeviceSecurity
import com.stridelikeaboss.core.auth.OAuthFlow
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.network.AppAccessSource
import kotlinx.coroutines.flow.Flow

/** What a sign-in runs on: the app's real parts, or a debug build's stub. */
internal class SignInServices(
    val flow: OAuthFlow,
    val access: AppAccessSource,
    /** Whether a token pair is stored: the current answer first, then each change. */
    val signedIn: Flow<Boolean>,
    val security: DeviceSecurity,
    val browser: AuthorizeBrowser,
    val web: StrideWeb,
    /** Read at each press, so a renamed device signs in under its new name. */
    val device: () -> DeviceDetails
)

/** The Stride web pages the app opens in the browser, on the server this build signs in to. */
internal class StrideWeb(server: ServerConfig) {
    private val origin = server.origin
    val signUp: String = "$origin/users/register"
    val pricing: String = "$origin/pricing"

    /** The web's list of the person's devices, on their own settings page. */
    val devices: String = "$origin/users/settings?section=devices"
    val privacyPolicy: String = "$origin/privacy"

    /** Where the person deletes their account, on their own settings page. */
    val deleteAccount: String = "$origin/users/settings?section=danger_zone"

    /** The web's Review page on [taskId], marked `web=1` as the iOS app's link is, so it stays on the web. */
    fun review(taskId: Int): String = "$origin/review?task=$taskId&web=1"

    /** The web's page of [taskId] on [boardId], marked `web=1` as the iOS app's link is, so it stays on the web. */
    fun task(boardId: Int, taskId: Int): String = "$origin/boards/$boardId/tasks/$taskId/edit?web=1"

    /** The web's page of the board [boardId], marked `web=1` as the iOS app's link is, so it stays on the web. */
    fun board(boardId: Int): String = "$origin/boards/$boardId?web=1"

    /** The web's page of [goalId] on [boardId], marked `web=1` as the iOS app's link is, so it stays on the web. */
    fun goal(boardId: Int, goalId: Int): String = "$origin/boards/$boardId/goals/$goalId?web=1"

    /** The web's page of the target [targetId], marked `web=1` as the iOS app's link is, so it stays on the web. */
    fun target(targetId: Int): String = "$origin/targets/$targetId?web=1"
}

/**
 * A debug build's stub sign-in, which answers without a browser or a server.
 * A release build binds none, so it ignores the launch extra that asks for one.
 */
internal fun interface StubSignInSource {
    /** The stub named [mode], or null when [mode] names none. */
    fun services(mode: String?): SignInServices?
}

/** What the screen's activity does once for the view model. */
internal sealed interface SignInEffect {
    /** Open the authorize page, and say whether a browser took it. */
    data class OpenAuthorizePage(val url: String) : SignInEffect

    /** Open a Stride web page in a browser. */
    data class OpenWebPage(val url: String) : SignInEffect
}
