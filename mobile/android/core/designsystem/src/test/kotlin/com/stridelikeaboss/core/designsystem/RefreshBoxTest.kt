package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.RefreshBox
import com.stridelikeaboss.core.designsystem.testing.reloadWithTalkBack
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A list that a pull refreshes, and TalkBack without one. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class RefreshBoxTest {
    @get:Rule
    val compose = createComposeRule()

    private var refreshes = 0

    @Test
    fun `TalkBack's Reload refreshes with no pull`() {
        show()

        compose.reloadWithTalkBack("Reload")

        assertEquals(1, refreshes)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h914dp-xxhdpi")
    fun `TalkBack names Reload in the person's language`() {
        show()

        compose.reloadWithTalkBack("Neu laden")

        assertEquals(1, refreshes)
    }

    @Test
    fun `a pull refreshes too`() {
        show()

        pull()

        assertEquals(1, refreshes)
    }

    @Test
    fun `a box that is off offers TalkBack no Reload`() {
        show(enabled = false)

        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).assertCountEquals(0)
    }

    @Test
    fun `a box that is off takes no pull`() {
        show(enabled = false)

        pull()

        assertEquals(0, refreshes)
    }

    private fun pull() {
        compose.onNodeWithTag(LIST).performTouchInput { swipeDown() }
        compose.waitForIdle()
    }

    private fun show(enabled: Boolean = true) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                RefreshBox(refreshing = false, onRefresh = { refreshes += 1 }, enabled = enabled) {
                    Text("Row", Modifier.fillMaxSize().verticalScroll(rememberScrollState()).testTag(LIST))
                }
            }
        }
    }

    private companion object {
        const val LIST = "list"
    }
}
