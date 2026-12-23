package com.stridelikeaboss.app

import android.app.Application
import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.push.StubNotifySource
import com.stridelikeaboss.app.signin.DebugSignInModule
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.app.signin.StubSignInSource
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.network.ShellSummarySource
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import dagger.hilt.android.testing.HiltTestApplication
import dagger.hilt.android.testing.UninstallModules
import dagger.hilt.components.SingletonComponent
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * When the running app loads the shell's summary: once when the shell starts
 * showing, again on each return to the front, and never for the stop and
 * start a new configuration brings. The debug build's stubs stay, with the
 * shell's counting its loads.
 */
@HiltAndroidTest
@UninstallModules(DebugSignInModule::class)
@RunWith(AndroidJUnit4::class)
@Config(application = HiltTestApplication::class, qualifiers = "w411dp-h914dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShellRefreshTest {
    @get:Rule(order = 0)
    val hilt = HiltAndroidRule(this)

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val now = app.getString(DesignR.string.tab_now)
    private val waiting = app.resources.getQuantityString(DesignR.plurals.goal_waiting_on_you, COUNT, COUNT)

    @Before
    fun start() {
        loads.set(0)
    }

    @Test
    fun `a new configuration loads the summary no second time`() {
        signIn().use { scenario ->
            scenario.recreate()
            compose.waitUntilExactlyOneExists(hasText(now) and hasWaiting(), WAIT_MILLIS)
            compose.waitForIdle()

            assertEquals(1, loads.get())
        }
    }

    @Test
    fun `a return to the front loads the summary again`() {
        signIn().use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            scenario.moveToState(Lifecycle.State.RESUMED)
            compose.waitForIdle()

            assertEquals(2, loads.get())
        }
    }

    /** Launches the app signed out, presses Sign in and waits for the shell's summary. */
    private fun signIn(): ActivityScenario<MainActivity> {
        val launch = Intent(app, MainActivity::class.java).putExtra(SignInViewModel.STUB_EXTRA, "allow")
        val scenario = ActivityScenario.launch<MainActivity>(launch)
        val signIn = app.getString(DesignR.string.sign_in_action)
        compose.waitUntilExactlyOneExists(hasText(signIn), WAIT_MILLIS)
        compose.onNodeWithText(signIn).performScrollTo().performClick()
        compose.waitUntilExactlyOneExists(hasText(now) and hasWaiting(), WAIT_MILLIS)
        compose.waitForIdle()
        assertEquals(1, loads.get())
        return scenario
    }

    private fun hasWaiting() = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, waiting)

    /** The debug build's stubs, the shell's counting each load. */
    @Module
    @InstallIn(SingletonComponent::class)
    internal object CountingStubModule {
        @Provides
        fun stubSignIn(server: ServerConfig): StubSignInSource = DebugSignInModule.stubSignIn(server, DeviceClass.PHONE)

        /** Answered already, so the shell shows as soon as the stub signs in. */
        @Provides
        fun stubNotify(): StubNotifySource = DebugSignInModule.stubNotify()

        @Provides
        fun stubShell(): StubShellSource = StubShellSource { mode ->
            DebugSignInModule.stubShell().summary(mode)?.let { stub ->
                ShellSummarySource {
                    loads.incrementAndGet()
                    stub.load()
                }
            }
        }
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L

        /** The decisions waiting in the stub's fixtures. */
        const val COUNT = 4

        val loads = AtomicInteger()
    }
}
