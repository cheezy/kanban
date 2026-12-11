package com.stridelikeaboss.feature.now

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertSame
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1400dp-xxhdpi")
class NowSheetRotationTest {
    @get:Rule
    val compose = createAndroidComposeRule<NowSheetHostActivity>()

    @Test
    fun `the Reply sheet and its draft survive a rotation`() {
        lateinit var before: NowViewModel
        compose.activityRule.scenario.onActivity { activity ->
            before = activity.viewModel
            activity.viewModel.act(NowCard.of(NowDecisions.released, NOW), NowAction.REPLY)
            activity.viewModel.updateDraft("返信は後で")
        }
        compose.onNodeWithText("返信は後で").assertIsDisplayed()

        compose.activityRule.scenario.recreate()

        compose.onNodeWithText("返信は後で").assertIsDisplayed()
        compose.activityRule.scenario.onActivity { activity -> assertSame(before, activity.viewModel) }
    }
}
