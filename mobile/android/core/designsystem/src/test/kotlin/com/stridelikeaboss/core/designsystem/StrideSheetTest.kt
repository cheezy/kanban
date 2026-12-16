package com.stridelikeaboss.core.designsystem

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** How far a sheet opens. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class StrideSheetTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `a sheet taller than half the window opens whole`() {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                StrideSheet(title = TITLE, onDismissRequest = {}) {
                    Spacer(Modifier.height(TALL))
                    Text(LAST)
                }
            }
        }

        compose.onNodeWithText(TITLE).assertIsDisplayed()
        compose.onNodeWithText(LAST).assertIsDisplayed()
    }

    private companion object {
        const val TITLE = "Sheet"
        const val LAST = "Last row"

        /** More than half the 914 dp window, less than all of it with the title. */
        val TALL = 640.dp
    }
}
