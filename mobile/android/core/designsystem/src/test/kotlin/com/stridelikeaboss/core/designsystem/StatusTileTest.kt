package com.stridelikeaboss.core.designsystem

import android.content.Context
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.StatusTile
import com.stridelikeaboss.core.designsystem.component.TargetStatus
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What TalkBack reads from a Targets status tile. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class StatusTileTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a tile reads its count and its status as one`() {
        show(TargetStatus.Missed, 3)

        assertEquals(listOf("3", context.getString(R.string.target_status_missed)), tileTexts())
    }

    @Test
    fun `a tile writes its count as the locale does`() {
        show(TargetStatus.OnTrack, 1234)

        assertEquals("1,234", tileTexts().first())
    }

    private fun show(status: TargetStatus, count: Int) {
        compose.setContent {
            StrideTheme(darkTheme = false) { StatusTile(status, count) }
        }
    }

    private fun tileTexts(): List<String> = compose.onRoot()
        .fetchSemanticsNode()
        .children
        .single()
        .config[SemanticsProperties.Text]
        .map { text -> text.text }
}
