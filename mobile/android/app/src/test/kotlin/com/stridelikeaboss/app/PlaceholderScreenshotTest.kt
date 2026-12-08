package com.stridelikeaboss.app

import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class PlaceholderScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun light() {
        compose.setContent { StrideTheme(darkTheme = false) { PlaceholderScreen() } }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    @Test
    fun dark() {
        compose.setContent { StrideTheme(darkTheme = true) { PlaceholderScreen() } }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }
}
