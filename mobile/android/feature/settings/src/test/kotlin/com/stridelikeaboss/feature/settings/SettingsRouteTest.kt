package com.stridelikeaboss.feature.settings

import android.os.SystemClock
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.addCallback
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.lifecycle.Lifecycle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.data.SettingsSave
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.Lazy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Settings over its view model: what a tap changes, on the screen and under it. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1900dp-xhdpi")
class SettingsRouteTest {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val source = FakeSettingsSource()
    private val device = FakeDevice()
    private val left = mutableListOf<String>()
    private val viewModel by lazy {
        val services = SettingsServices(
            source,
            DeviceSignOut(device, device),
            { "Asia/Kolkata" },
            UnconfinedTestDispatcher()
        )
        SettingsViewModel(Lazy { services })
    }

    @Test
    fun `the rows that lead out of Settings lead to their own places`() {
        show()
        compose.onNodeWithTag(SettingsTags.SOUNDS).performClick()
        compose.onNodeWithTag(SettingsTags.DEVICES).performClick()
        compose.onNodeWithTag(SettingsTags.PRIVACY_POLICY).performClick()
        compose.onNodeWithTag(SettingsTags.DELETE_ACCOUNT).performClick()
        compose.onNodeWithText("Sam Rivera").assertExists()

        assertEquals(listOf("notification settings", "devices", "privacy policy", "delete account"), left)
    }

    @Test
    fun `Sign out asks first and does nothing until it is answered`() {
        show()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).performClick()
        compose.onNodeWithText("Sign out of this device?").assertExists()
        assertEquals(emptyList<String>(), device.steps)

        compose.onNodeWithText("Sign out").performClick()
        compose.waitForIdle()

        assertEquals(FakeDevice.ONLINE_STEPS, device.steps)
    }

    @Test
    fun `offline the person can still sign out, with nothing asked of the server`() {
        source.connected.value = false
        show()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).performClick()
        compose.onNodeWithText("Sign out").performClick()
        compose.waitForIdle()

        assertEquals(FakeDevice.LOCAL_STEPS, device.steps)
    }

    @Test
    fun `a sign-out that failed can be tried again`() {
        device.clears = false
        show()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).performClick()
        compose.onNodeWithText("Sign out").performClick()
        compose.waitForIdle()

        compose.onNodeWithText("Sign out of this device").assertIsEnabled()
    }

    @Test
    fun `Back is held while the device signs out and leads on before it`() {
        device.revokeWaits = CompletableDeferred()
        var backs = 0
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.addCallback { backs += 1 } }
        show()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        assertEquals(1, backs)

        compose.onNodeWithTag(SettingsTags.SIGN_OUT).performClick()
        compose.onNodeWithText("Sign out").performClick()
        compose.waitForIdle()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }

        compose.onNodeWithText("Signing out…").assertIsNotEnabled()
        assertEquals(1, backs)
    }

    @Test
    fun `the plan lapsing while Settings is open takes the settings away and keeps Sign out`() {
        source.answers += SettingsSave.PlanRequired
        show()
        compose.onNodeWithText("Mentioned").assertIsOff().performClick()
        compose.waitForIdle()

        compose.onNodeWithText("Notification settings are part of the Organization plan.").assertExists()
        compose.onNodeWithText("Mentioned").assertDoesNotExist()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertIsEnabled()
    }

    @Test
    fun `the plan lapsing while the zone list is open closes it`() {
        source.answers += SettingsSave.PlanRequired
        source.saveWaits = CompletableDeferred()
        show()
        compose.onNodeWithText("Mentioned").performClick()
        compose.onNodeWithTag(SettingsTags.ZONE).performClick()
        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).assertExists()

        source.saveWaits?.complete(Unit)
        compose.waitForIdle()

        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).assertDoesNotExist()
    }

    @Test
    @Config(qualifiers = "ja-w411dp-h1900dp-xhdpi")
    fun `a zone searched for in hiragana is found, chosen and saved`() {
        // Robolectric starts in 1970, when Paris had no summer time and so no year-round name.
        SystemClock.setCurrentTimeMillis(FETCHED.toEpochMilli())
        show()
        compose.onNodeWithTag(SettingsTags.ZONE).performClick()
        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).performTextInput("ぱり")
        compose.waitForIdle()
        compose.onNode(hasTestTag(SettingsTags.ZONE_CHOICE) and hasText("パリ")).performClick()
        compose.waitForIdle()

        assertEquals(listOf<SettingsChange>(SettingsChange.Zone("Europe/Paris")), source.saves)
        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).assertDoesNotExist()
        compose.onNodeWithTag(SettingsTags.ZONE).assertTextContains("中央ヨーロッパ時間")
    }

    @Test
    @Config(qualifiers = "ja-w411dp-h1900dp-xhdpi")
    fun `a zone Japanese does not know is said to match nothing`() {
        show()
        compose.onNodeWithTag(SettingsTags.ZONE).performClick()
        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).performTextInput("火星")
        compose.waitForIdle()

        compose.onNodeWithText("「火星」", substring = true).assertExists()
        compose.onNodeWithTag(SettingsTags.ZONE_CHOICE).assertDoesNotExist()
    }

    @Test
    fun `the device's own clock is read again on each return`() {
        clock("12")
        show()
        compose.onNodeWithTag(SettingsTags.STARTS).assertTextContains("10:00 PM")

        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        clock("24")
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        compose.waitForIdle()

        compose.onNodeWithTag(SettingsTags.STARTS).assertTextContains("22:00")
    }

    private fun clock(hours: String) {
        Settings.System.putString(compose.activity.contentResolver, Settings.System.TIME_12_24, hours)
    }

    private fun show() {
        val navigator = object : SettingsNavigator {
            override fun back() {
                left += "back"
            }

            override fun openNotificationSettings() {
                left += "notification settings"
            }

            override fun openDevices() {
                left += "devices"
            }

            override fun openPrivacyPolicy() {
                left += "privacy policy"
            }

            override fun openDeleteAccount() {
                left += "delete account"
            }
        }
        compose.setContent { StrideTheme(darkTheme = false) { SettingsRoute(viewModel, navigator) } }
        compose.runOnUiThread { viewModel.start() }
        compose.waitForIdle()
    }
}
