package com.stridelikeaboss.app

import android.content.Context
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.GraphicsMode

// Robolectric's legacy graphics cannot draw the screen's vector icon.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StrideAppTest {
    @get:Rule
    val compose = createComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `the app shows until an update is required`() {
        compose.setContent { StrideTheme { StrideApp(state = AppUiState.Placeholder, onOpenStore = {}) } }

        compose.onNodeWithText(context.getString(R.string.app_name)).assertIsDisplayed()
        compose.onNodeWithText(context.getString(DesignR.string.update_required_title)).assertDoesNotExist()
    }

    @Test
    fun `a required update replaces the app and its button opens the store link`() {
        val opened = mutableListOf<String>()
        compose.setContent {
            StrideTheme { StrideApp(state = AppUiState.UpdateRequired(LINK), onOpenStore = { opened += it }) }
        }

        compose.onNodeWithText(context.getString(R.string.app_name)).assertDoesNotExist()
        compose.onNode(isHeading()).assertTextEquals(context.getString(DesignR.string.update_required_title))
        compose.onNodeWithText(context.getString(DesignR.string.update_required_message)).assertIsDisplayed()
        // The App Store button is iOS's, and Android's resources leave its string out.
        compose.onNodeWithText(APP_STORE, substring = true).assertDoesNotExist()
        compose.onNodeWithText(context.getString(DesignR.string.update_required_action_play))
            .assertHasClickAction()
            .performClick()

        assertEquals(listOf(LINK), opened)
    }

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val APP_STORE = "App Store"
    }
}
