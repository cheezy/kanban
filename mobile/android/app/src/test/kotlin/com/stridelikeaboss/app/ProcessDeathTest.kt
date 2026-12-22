package com.stridelikeaboss.app

import android.content.Intent
import android.os.Bundle
import android.os.Parcel
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.StubApp.Companion.PHONE
import com.stridelikeaboss.app.StubApp.Companion.UNFOLDED
import com.stridelikeaboss.app.agents.StubAgentSource
import com.stridelikeaboss.app.agents.StubGoalDetailSource
import com.stridelikeaboss.app.agents.StubTargetDetailSource
import com.stridelikeaboss.app.agents.StubTargetSource
import com.stridelikeaboss.app.capture.StubCaptureSource
import com.stridelikeaboss.app.push.StubNotifySource
import com.stridelikeaboss.app.review.StubReviewFileSource
import com.stridelikeaboss.app.review.StubReviewQueueSource
import com.stridelikeaboss.app.review.StubReviewSource
import com.stridelikeaboss.app.signin.DebugSignInModule
import com.stridelikeaboss.app.signin.SignInServices
import com.stridelikeaboss.app.signin.StubSignInSource
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import dagger.hilt.android.testing.HiltTestApplication
import dagger.hilt.android.testing.UninstallModules
import dagger.hilt.components.SingletonComponent
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * What shows after Android ended the app's process behind another app and the
 * person comes back, still signed in: only what the activity saved is left,
 * read back from a parcel by an activity with view models of its own.
 */
@HiltAndroidTest
@UninstallModules(DebugSignInModule::class)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(application = HiltTestApplication::class, qualifiers = PHONE)
class ProcessDeathTest {
    @get:Rule(order = 0)
    val hilt = HiltAndroidRule(this)

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val app = StubApp(compose)
    private lateinit var activity: ActivityController<MainActivity>

    @Before
    fun signIn() {
        session = null
        activity = Robolectric.buildActivity(MainActivity::class.java, app.launch).setup()
        app.signIn()
    }

    @After
    fun closeTheApp() {
        activity.close()
    }

    @Test
    fun `a picked target shows again after process death`() {
        app.pickTarget()

        dieAndReturn()

        app.shows(app.risk)
        app.shows(app.backToTargets)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `beside the rail the picked target shows again after process death`() {
        app.pickTarget()

        dieAndReturn()

        app.shows(app.risk)
        app.shows(app.rail)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `a target picked unfolded shows alone in the app reopened folded after process death`() {
        app.pickTarget()

        dieAndReturn(PHONE)

        app.shows(app.risk)
        app.shows(app.backToTargets)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `beside the rail the picked review shows again after process death`() {
        app.pickReview()

        dieAndReturn()

        app.shows(app.reviewRow and isSelected())
        app.shows(app.reviewSummary)
    }

    @Test
    fun `a task over a goal shows again with the goal behind it`() {
        app.openTaskOverGoal()

        dieAndReturn()

        app.shows(app.taskTitle)
        app.tap(hasContentDescription(app.string(DesignR.string.shell_back)))
        app.shows(app.partOfTarget)
    }

    @Test
    fun `the open New task sheet shows again`() {
        app.tap(hasText(app.string(DesignR.string.shell_new_task)) and hasClickAction())
        app.shows(app.captureField)

        dieAndReturn()

        app.shows(app.captureField)
    }

    @Test
    fun `another app's launch cannot set where the shell opens`() {
        val forged = Bundle().apply {
            putString("selected", Destination.AGENTS.name)
            putStringArrayList(Destination.AGENTS.name, arrayListOf("target:31"))
        }

        launchedByAnotherApp(Intent(app.launch).putExtra(ShellSavedState.KEY, forged))

        app.shows(app.tab(Destination.NOW) and isSelected())
        app.hides(app.risk)
    }

    @Test
    fun `another app's launch cannot write a New task draft`() {
        launchedByAnotherApp(Intent(app.launch).putExtra("capture_open", true).putExtra("capture_title", FORGED))

        app.tap(hasText(app.string(DesignR.string.shell_new_task)) and hasClickAction())

        app.shows(app.captureField)
        app.hides(hasText(FORGED))
    }

    /** Ends the app and starts it signed in from [launch], with nothing saved. */
    private fun launchedByAnotherApp(launch: Intent) {
        activity.pause().stop().destroy()
        activity = Robolectric.buildActivity(MainActivity::class.java, launch).setup()
    }

    /** Ends the activity and its view models and builds another from what it saved, in a window of [qualifiers]. */
    private fun dieAndReturn(qualifiers: String? = null) {
        val saved = Bundle()
        activity.pause().stop().saveInstanceState(saved).destroy()
        qualifiers?.let(RuntimeEnvironment::setQualifiers)
        activity = Robolectric.buildActivity(MainActivity::class.java, app.launch).setup(parceled(saved))
    }

    private fun parceled(saved: Bundle): Bundle {
        val parcel = Parcel.obtain()
        parcel.writeBundle(saved)
        parcel.setDataPosition(0)
        val read = requireNotNull(parcel.readBundle(javaClass.classLoader))
        parcel.recycle()
        return read
    }

    /** The debug build's stubs these tests open, its sign-in kept as the token store keeps the app's. */
    @Module
    @InstallIn(SingletonComponent::class)
    internal object SignedInStubModule {
        @Provides
        fun signIn(server: ServerConfig): StubSignInSource = StubSignInSource { mode ->
            session ?: DebugSignInModule.stubSignIn(server).services(mode).also { session = it }
        }

        @Provides
        fun shell(): StubShellSource = DebugSignInModule.stubShell()

        @Provides
        fun prompt(): StubNotifySource = DebugSignInModule.stubNotify()

        @Provides
        fun agents(): StubAgentSource = DebugSignInModule.stubAgents()

        @Provides
        fun targets(): StubTargetSource = DebugSignInModule.stubTargets()

        @Provides
        fun target(): StubTargetDetailSource = DebugSignInModule.stubTarget()

        @Provides
        fun goal(): StubGoalDetailSource = DebugSignInModule.stubGoal()

        @Provides
        fun reviewQueue(server: ServerConfig): StubReviewQueueSource = DebugSignInModule.stubReviewQueue(server)

        @Provides
        fun review(): StubReviewSource = DebugSignInModule.stubReview()

        @Provides
        fun reviewFile(): StubReviewFileSource = DebugSignInModule.stubReviewFile()

        @Provides
        fun capture(): StubCaptureSource = DebugSignInModule.stubCapture()
    }

    private companion object {
        const val FORGED = "Written by another app"
        var session: SignInServices? = null
    }
}
