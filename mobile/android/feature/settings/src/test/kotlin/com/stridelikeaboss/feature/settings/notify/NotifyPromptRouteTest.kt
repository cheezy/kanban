package com.stridelikeaboss.feature.settings.notify

import android.Manifest
import android.content.pm.PackageManager
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowActivity.PermissionsRequest

/** The prompt in an activity: what it asks Android for, and what Android's answer does. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class NotifyPromptRouteTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<NotifyPromptHostActivity>

    @After
    fun close() {
        scenario.close()
        NotifyPromptHostActivity.asksPermission = true
    }

    @Test
    fun `opening the prompt asks Android for nothing`() {
        launch()

        compose.onNodeWithText("Turn on notifications").assertIsEnabled()
        assertNull(asked())
    }

    @Test
    fun `Turn on asks Android for the notification permission alone and holds the buttons`() {
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        compose.waitForIdle()

        assertEquals(listOf(Manifest.permission.POST_NOTIFICATIONS), asked()?.requestedPermissions?.toList())
        compose.onNodeWithText("Turn on notifications").assertIsNotEnabled()
        compose.onNodeWithText("Not now").assertIsNotEnabled()
        assertEquals(0, hosted().settings.saves.size)
    }

    @Test
    fun `a grant saves the choices and registers`() {
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        answer(PackageManager.PERMISSION_GRANTED)

        assertEquals(1, hosted().settings.saves.size)
        assertEquals(1, hosted().push.registers)
    }

    @Test
    fun `a denial saves the choices and registers nothing`() {
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        answer(PackageManager.PERMISSION_DENIED)

        assertEquals(1, hosted().settings.saves.size)
        assertEquals(0, hosted().push.registers)
        assertEquals(NotifyGate.ANSWERED, hosted().viewModel.gate.value)
    }

    @Test
    fun `an answer that comes after a rotation still lands`() {
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        compose.waitForIdle()
        val request = checkNotNull(asked())
        scenario.recreate()
        answer(PackageManager.PERMISSION_GRANTED, request)

        assertEquals(1, hosted().settings.saves.size)
        assertEquals(1, hosted().push.registers)
    }

    @Test
    fun `a rotation while Android asks does not ask twice`() {
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        compose.waitForIdle()
        scenario.recreate()
        compose.waitForIdle()

        assertNull(asked())
        assertEquals(1, hosted().settings.loads)
    }

    @Test
    fun `Android 12 is asked for nothing`() {
        NotifyPromptHostActivity.asksPermission = false
        launch()
        compose.onNodeWithText("Turn on notifications").performClick()
        compose.waitForIdle()

        assertNull(asked())
        assertEquals(1, hosted().settings.saves.size)
        assertEquals(1, hosted().push.registers)
    }

    private fun launch() {
        scenario = ActivityScenario.launch(NotifyPromptHostActivity::class.java)
        compose.waitForIdle()
    }

    private fun hosted(): NotifyPromptHostActivity.Hosted = onActivity { activity -> activity.hosted }

    /** The permission this activity asked Android for, or null when it asked for none. */
    private fun asked(): PermissionsRequest? = onActivity { activity -> shadowOf(activity).lastRequestedPermission }

    private fun answer(result: Int, request: PermissionsRequest = requestNow()) {
        scenario.onActivity { activity ->
            activity.onRequestPermissionsResult(
                request.requestCode,
                request.requestedPermissions,
                intArrayOf(result)
            )
        }
        compose.waitForIdle()
    }

    private fun requestNow(): PermissionsRequest {
        compose.waitForIdle()
        return checkNotNull(asked())
    }

    private fun <T> onActivity(read: (NotifyPromptHostActivity) -> T): T {
        val values = mutableListOf<T>()
        scenario.onActivity { activity -> values += read(activity) }
        return values.single()
    }
}
