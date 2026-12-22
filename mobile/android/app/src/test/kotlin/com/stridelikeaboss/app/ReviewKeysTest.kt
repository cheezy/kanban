package com.stridelikeaboss.app

import android.view.KeyEvent
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.pressKey
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.StubApp.Companion.PHONE
import com.stridelikeaboss.app.StubApp.Companion.TABLET
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The review's keys in the running app, from screen to screen and under the shell's own sheets. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE)
class ReviewKeysTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = StubApp(compose)

    @Test
    fun `on a phone J and K go on working on each review they open`() = onAReview { scenario ->
        press("J")
        assertEquals(ShellRoute.Review(SECOND), scenario.shell().stack.last())

        press("J")
        assertEquals(ShellRoute.Review(THIRD), scenario.shell().stack.last())

        press("K")
        assertEquals(ShellRoute.Review(SECOND), scenario.shell().stack.last())
    }

    @Test
    fun `on a phone J stops at the end of the queue and stays on the review`() = onAReview { scenario ->
        press("JJJJ")

        assertEquals(listOf(ShellRoute.Home(Destination.REVIEW), ShellRoute.Review(THIRD)), scenario.shell().stack)
    }

    @Test
    fun `on a phone F turns the file on the pushed file screen, and J works again after back`() =
        onAReview { scenario ->
            app.tap(hasContentDescription(FIRST_FILE, substring = true) and hasClickAction())
            app.shows(hasText("1 of 3"))

            press("F")
            app.shows(hasText("2 of 3"))
            compose.onNode(hasText("2 of 3")).assertIsDisplayed()

            scenario.onActivity { activity -> activity.onBackPressedDispatcher.onBackPressed() }
            app.shows(app.reviewSummary)
            press("J")
            assertEquals(ShellRoute.Review(SECOND), scenario.shell().stack.last())
        }

    @Test
    fun `on a phone the keys wait while New task is open`() = onAReview { scenario ->
        scenario.onActivity { activity -> activity.shell().actions.openNewTask() }
        app.shows(app.captureField)

        press("JAR")

        assertEquals(ShellRoute.Review(FIRST), scenario.shell().stack.last())
        app.hides(app.changesField)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `on a tablet J picks the next row and F turns the file beside it`() = onAReview { scenario ->
        press("J")
        app.shows(hasText(SECOND_IDENTIFIER, substring = true) and isSelected())
        assertEquals(SECOND, scenario.shell().pickedReview)

        press("F")
        app.shows(hasText("2 of 3"))
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `on a tablet the keys wait while New task is open`() = onAReview { scenario ->
        scenario.onActivity { activity -> activity.shell().actions.openNewTask() }
        app.shows(app.captureField)

        press("JAR")

        assertEquals(FIRST, scenario.shell().pickedReview)
        app.hides(app.changesField)
    }

    private fun onAReview(test: (ActivityScenario<MainActivity>) -> Unit) {
        ActivityScenario.launch<MainActivity>(app.launch).use { scenario ->
            app.signIn()
            app.pickReview()
            test(scenario)
        }
    }

    /** Presses each key in the activity's own window, which lies under a sheet's. */
    private fun press(letters: String) {
        for (letter in letters) {
            val key = Key(KeyEvent.keyCodeFromString("KEYCODE_$letter"))
            compose.onAllNodes(isRoot()).onFirst().performKeyInput { pressKey(key) }
            compose.waitForIdle()
        }
    }

    private fun MainActivity.shell(): ShellViewModel = ViewModelProvider(this)[ShellViewModel::class.java]

    private fun ActivityScenario<MainActivity>.shell(): ShellState {
        lateinit var state: ShellState
        onActivity { activity -> state = activity.shell().uiState.value }
        return state
    }

    private companion object {
        /** The fixtures' queue, and the first review's first file. */
        const val FIRST = 4812
        const val SECOND = 4818
        const val THIRD = 4821
        const val SECOND_IDENTIFIER = "W118"
        const val FIRST_FILE = "SignInView.swift"
    }
}
