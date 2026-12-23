package com.stridelikeaboss.core.designsystem

import android.content.Context
import android.provider.Settings
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.COLOR_CORRECTION
import com.stridelikeaboss.core.designsystem.component.VERDICT_DOT_TAG
import com.stridelikeaboss.core.designsystem.component.VERDICT_SYMBOL_TAG
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictPill
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** A verdict's mark for a person who tells its colours apart badly: a symbol for the dot. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class VerdictSymbolTest {
    @get:Rule
    val compose = createComposeRule()

    private val resolver = ApplicationProvider.getApplicationContext<Context>().contentResolver

    @Test
    fun `with colour correction on a verdict shows a symbol for its dot`() {
        Settings.Secure.putInt(resolver, COLOR_CORRECTION, 1)
        show(VerdictState.Failed)

        marks(VERDICT_SYMBOL_TAG).assertCountEquals(1)
        marks(VERDICT_DOT_TAG).assertCountEquals(0)
    }

    @Test
    fun `with colour correction off a verdict shows the board's dot`() {
        Settings.Secure.putInt(resolver, COLOR_CORRECTION, 0)
        show(VerdictState.Failed)

        marks(VERDICT_DOT_TAG).assertCountEquals(1)
        marks(VERDICT_SYMBOL_TAG).assertCountEquals(0)
    }

    @Test
    fun `on a phone that never set colour correction a verdict shows the board's dot`() {
        show(VerdictState.Passed)

        marks(VERDICT_DOT_TAG).assertCountEquals(1)
    }

    @Test
    fun `passed, failed and not assessed each have a symbol of their own`() {
        assertEquals(
            listOf(R.drawable.ic_check, R.drawable.ic_cross, R.drawable.ic_minus),
            listOf(VerdictState.Passed, VerdictState.Failed, VerdictState.NotAssessed).map { state -> state.symbol }
        )
    }

    @Test
    fun `TalkBack reads the same sentence with the symbol as with the dot`() {
        Settings.Secure.putInt(resolver, COLOR_CORRECTION, 1)
        show(VerdictState.Failed)

        compose.onNodeWithContentDescription("Patterns failed").assertExists()
    }

    private fun marks(tag: String) = compose.onAllNodesWithTag(tag, useUnmergedTree = true)

    private fun show(state: VerdictState) {
        compose.setContent {
            StrideTheme(darkTheme = false) { VerdictPill(Verdict(VerdictSection.Patterns, state)) }
        }
    }
}
