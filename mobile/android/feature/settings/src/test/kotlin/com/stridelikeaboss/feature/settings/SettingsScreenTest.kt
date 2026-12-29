package com.stridelikeaboss.feature.settings

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.LocalTime
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What Settings shows for its state, and what a tap on it sends. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h1900dp-xhdpi")
class SettingsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val sent = mutableListOf<Any>()

    /** The theme's colours, once [show] has shown Settings in it. */
    private lateinit var colors: StrideColors
    private val loaded = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED)

    @Before
    fun checkAccessibility() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `a mode row sends the mode and says which is chosen`() {
        show(loaded)
        compose.onNodeWithText("Only when it blocks something").assertIsSelected()
        compose.onNodeWithText("Every event").performClick()

        assertEquals(listOf<Any>(SettingsChange.Mode(NotifyMode.EVERY)), sent)
    }

    @Test
    fun `Custom is said to be chosen and takes no tap`() {
        show(loaded.copy(stored = NEITHER_MODE))

        compose.onNodeWithTag(SettingsTags.CUSTOM).assertTextContains("Custom")
        assertEquals(0, count(hasText("Custom") and hasClickAction()))
    }

    @Test
    fun `an event's whole row is its switch`() {
        show(loaded)
        compose.onNodeWithText("Review requested").assertIsOn().performClick()
        compose.onNodeWithText("Mentioned").assertIsOff().performClick()

        assertEquals(
            listOf<Any>(
                SettingsChange.Event(PushEvent.REVIEW_REQUESTED, on = false),
                SettingsChange.Event(PushEvent.MENTIONED, on = true)
            ),
            sent
        )
    }

    @Test
    fun `an event is read once, as a switch`() {
        show(loaded)

        val role = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch)
        assertEquals(1, count(hasText("Mentioned") and role))
        // Nine events and the quiet hours, with no second node for a drawn switch.
        assertEquals(10, count(role))
    }

    @Test
    fun `the quiet hours' switch sends no zone of its own`() {
        show(loaded)
        compose.onNodeWithTag(SettingsTags.QUIET_HOURS).assertIsOn().performClick()

        assertEquals(listOf<Any>(SettingsChange.QuietHours(on = false, zone = null)), sent)
    }

    @Test
    fun `quiet hours that are off show their times and none of their rows`() {
        show(loaded.copy(stored = DECISIONS_ONLY.copy(quietHoursEnabled = false)))

        compose.onNodeWithTag(SettingsTags.QUIET_HOURS).assertTextContains("22:00 to 07:00, United Kingdom Time")
        assertEquals(0, count(hasText("Starts")))
        assertEquals(0, count(hasText("Time zone")))
    }

    @Test
    fun `quiet hours across midnight show their start before their end`() {
        show(loaded)

        compose.onNodeWithTag(SettingsTags.STARTS).assertTextContains("22:00")
        compose.onNodeWithTag(SettingsTags.ENDS).assertTextContains("07:00")
    }

    @Test
    fun `the quiet hours' rows open what they are changed in`() {
        show(loaded)
        compose.onNodeWithTag(SettingsTags.STARTS).performClick()
        compose.onNodeWithTag(SettingsTags.ENDS).performClick()
        compose.onNodeWithTag(SettingsTags.ZONE).performClick()

        assertEquals(listOf<Any>(SettingsDialog.STARTS, SettingsDialog.ENDS, SettingsDialog.ZONE), sent)
    }

    @Test
    fun `the sound row opens the app's notification settings`() {
        show(loaded)
        compose.onNodeWithText("Sound and vibration for each event in Android settings").performClick()

        assertEquals(listOf<Any>("sounds"), sent)
    }

    @Test
    fun `the back arrow, the devices row and Sign out send their own`() {
        show(loaded)
        compose.onNodeWithContentDescription("Back to Now").performClick()
        compose.onNodeWithText("Manage your other devices on the web").performClick()
        compose.onNodeWithText("Sign out of this device").performClick()

        assertEquals(listOf<Any>("back", "devices", SettingsDialog.SIGN_OUT), sent)
    }

    @Test
    fun `the account's links send their own`() {
        show(loaded)
        compose.onNodeWithText("Privacy Policy").performClick()
        compose.onNodeWithText("Delete your account").performClick()

        assertEquals(listOf<Any>("privacy policy", "delete account"), sent)
    }

    @Test
    fun `offline the account's links still lead on`() {
        show(loaded.copy(online = false))
        compose.onNodeWithTag(SettingsTags.PRIVACY_POLICY).assertIsEnabled().performClick()
        compose.onNodeWithTag(SettingsTags.DELETE_ACCOUNT).assertIsEnabled().performClick()

        assertEquals(listOf<Any>("privacy policy", "delete account"), sent)
    }

    @Test
    fun `the account's links show while nothing has been read yet`() {
        show(SettingsUiState())

        compose.onNodeWithTag(SettingsTags.PRIVACY_POLICY).assertIsEnabled()
        compose.onNodeWithTag(SettingsTags.DELETE_ACCOUNT).assertIsEnabled()
    }

    @Test
    fun `the account's links show after a failed first read`() {
        show(SettingsUiState(account = SAM, lastLoadFailed = true))

        compose.onNodeWithTag(SettingsTags.PRIVACY_POLICY).assertIsEnabled()
        compose.onNodeWithTag(SettingsTags.DELETE_ACCOUNT).assertIsEnabled()
    }

    @Test
    fun `the sign-out question signs out only when it is answered so`() {
        show(loaded.copy(dialog = SettingsDialog.SIGN_OUT))
        compose.onNodeWithText("Sign out of this device?").assertExists()
        assertEquals(emptyList<Any>(), sent)

        compose.onNodeWithText("Sign out").performClick()

        assertEquals(listOf<Any>("signOut"), sent)
    }

    @Test
    fun `Cancel closes the sign-out question and signs nobody out`() {
        show(loaded.copy(dialog = SettingsDialog.SIGN_OUT))
        compose.onNodeWithText("Cancel").performClick()

        assertEquals(listOf<Any>("closeDialog"), sent)
    }

    @Test
    fun `a device being signed out can be left by no tap`() {
        show(loaded.copy(signingOut = true))

        compose.onNodeWithContentDescription("Back to Now").assertIsNotEnabled()
        compose.onNodeWithText("Signing out…").assertIsNotEnabled()
        compose.onNodeWithText("Every event").assertIsNotEnabled()
    }

    @Test
    fun `offline nothing changes and signing out still can`() {
        show(loaded.copy(online = false))

        compose.onNodeWithText("Offline · showing what you had at 9:30 AM").assertExists()
        compose.onNodeWithText("Changing these needs a connection.").assertExists()
        compose.onNodeWithText("Mentioned").assertIsNotEnabled()
        compose.onNodeWithTag(SettingsTags.STARTS).assertIsNotEnabled()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertIsEnabled()
        compose.onNodeWithTag(SettingsTags.SOUNDS).assertIsEnabled()
        assertEquals(0, count(hasText("Try again")))
    }

    @Test
    fun `an offline row is ink-3 and opaque`() {
        show(loaded.copy(online = false))

        assertEquals(colors.ink3, colorOf("Mentioned"))
        assertEquals(colors.ink3, colorOf("Starts"))
        assertEquals(1f, colorOf("Mentioned").alpha)
    }

    @Test
    fun `an event's dot is its status's colour, and a mention's the accent`() {
        show(loaded)

        val updates = SettingsEvent.all(DECISIONS_ONLY, decisions = false).associateBy(SettingsEvent::event)
        assertEquals(colors.stBlocked, SettingsEvent.all(DECISIONS_ONLY, decisions = true).last().dot(colors))
        assertEquals(colors.strideOrange, updates.getValue(PushEvent.MENTIONED).dot(colors))
        assertEquals(colors.stReady, updates.getValue(PushEvent.AGENT_WAITING).dot(colors))
    }

    @Test
    fun `a row that can be changed is not ink-3`() {
        show(loaded)

        assertEquals(colors.ink, colorOf("Mentioned"))
    }

    @Test
    fun `a saved copy with the network back offers Try again`() {
        show(loaded.copy(lastLoadFailed = true))
        compose.onNodeWithText("Try again").performClick()

        assertEquals(listOf<Any>("retry"), sent)
    }

    @Test
    fun `a failed first read offers Try again and still this device`() {
        show(SettingsUiState(account = SAM, lastLoadFailed = true))
        compose.onNodeWithText("Your settings couldn't be loaded.").assertExists()
        compose.onNodeWithText("Try again").performClick()

        assertEquals(listOf<Any>("retry"), sent)
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertIsEnabled()
    }

    @Test
    fun `loading is read as one`() {
        show(SettingsUiState())

        compose.onNodeWithContentDescription("Loading your settings").assertExists()
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertIsEnabled()
    }

    @Test
    fun `a plan without the app shows no setting and still signs out`() {
        show(loaded.copy(planRequired = true))

        compose.onNodeWithText("Notification settings are part of the Organization plan.").assertExists()
        assertEquals(0, count(hasText("Every event")))
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertIsEnabled()
    }

    @Test
    fun `a refusal shows between its row and the next, and closes`() {
        show(loaded.copy(notice = SettingsNotice(DesignR.string.settings_zone_unknown, SettingsField.ZONE)))

        val notice = compose.onNodeWithTag(SettingsTags.NOTICE).getUnclippedBoundsInRoot()
        assertTrue(compose.onNodeWithTag(SettingsTags.ZONE).getUnclippedBoundsInRoot().bottom <= notice.top)
        assertTrue(notice.bottom <= compose.onNodeWithTag(SettingsTags.SOUNDS).getUnclippedBoundsInRoot().top)
        compose.onNodeWithContentDescription("Close").performClick()
        assertEquals(listOf<Any>("closeNotice"), sent)
    }

    @Test
    fun `a person who is not an admin is told their admin can sign the device out`() {
        show(loaded)

        compose.onNodeWithTag(SettingsTags.DEVICE)
            .assertTextContains("Pixel 8")
            .assertTextContains("Signed in Nov 11, 2026 · your admin can sign it out")
    }

    @Test
    fun `an admin is told only when the device signed in`() {
        show(loaded.copy(account = SAM.copy(adminCanSignOut = false)))

        compose.onNodeWithTag(SettingsTags.DEVICE).assertTextContains("Signed in Nov 11, 2026")
    }

    @Test
    fun `the person is read once with their Organization`() {
        show(loaded)

        compose.onNodeWithTag(SettingsTags.ACCOUNT).assertTextContains("Sam Rivera").assertTextContains("Northwind")
        assertEquals(0, count(hasContentDescription("Sam Rivera")))
    }

    @Test
    fun `the groups are headings a screen reader can jump between`() {
        show(loaded)

        assertEquals(
            setOf("Settings", "Notify me", "Decisions", "Updates", "This device", "Account"),
            compose.onAllNodes(isHeading()).fetchSemanticsNodes().map { node ->
                node.config[SemanticsProperties.Text].single().text
            }.toSet()
        )
    }

    @Test
    fun `a 12-hour clock writes the quiet hours with their half of the day`() {
        show(loaded, is24Hour = false)

        compose.onNodeWithTag(SettingsTags.STARTS).assertTextContains("10:00 PM")
        compose.onNodeWithTag(SettingsTags.ENDS).assertTextContains("7:00 AM")
    }

    @Test
    fun `a 12-hour picker opens on the evening and saves it as 22`() {
        show(loaded.copy(dialog = SettingsDialog.STARTS), is24Hour = false)
        compose.onNodeWithText("PM").assertIsSelected()
        compose.onNodeWithText("Save").performClick()

        assertEquals(listOf<Any>("closeDialog", SettingsChange.Start(LocalTime.of(22, 0))), sent)
    }

    @Test
    fun `a 12-hour picker saves the morning it is turned to`() {
        show(loaded.copy(dialog = SettingsDialog.STARTS), is24Hour = false)
        compose.onNodeWithText("AM").performClick()
        compose.onNodeWithText("Save").performClick()

        assertEquals(listOf<Any>("closeDialog", SettingsChange.Start(LocalTime.of(10, 0))), sent)
    }

    @Test
    fun `a 12-hour picker saves midnight as midnight`() {
        val midnight = DECISIONS_ONLY.copy(quietEnd = LocalTime.MIDNIGHT)
        show(loaded.copy(stored = midnight, dialog = SettingsDialog.ENDS), is24Hour = false)
        compose.onNodeWithText("AM").assertIsSelected()
        compose.onNodeWithText("Save").performClick()

        assertEquals(listOf<Any>("closeDialog", SettingsChange.End(LocalTime.MIDNIGHT)), sent)
    }

    @Test
    fun `a 24-hour picker has no halves of the day`() {
        show(loaded.copy(dialog = SettingsDialog.STARTS))

        compose.onNodeWithTag(SettingsTags.TIME_PICKER).assertExists()
        assertEquals(0, count(hasText("PM")))
    }

    @Test
    fun `Cancel closes the picker and saves nothing`() {
        show(loaded.copy(dialog = SettingsDialog.STARTS))
        compose.onNodeWithText("Cancel").performClick()

        assertEquals(listOf<Any>("closeDialog"), sent)
    }

    @Test
    fun `the zone search sends what is typed with the reader's language`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE))
        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).performTextInput("tok")
        compose.waitForIdle()

        assertEquals(listOf<Any>("" to Locale.US, "tok" to Locale.US), sent)
    }

    @Test
    fun `a zone is chosen by its row, which closes the list`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults("", listOf(LONDON, TOKYO))))
        compose.onNodeWithText("London").assertIsSelected()
        sent.clear()
        compose.onNodeWithText("Tokyo").performClick()

        assertEquals(listOf<Any>("closeDialog", SettingsChange.Zone("Asia/Tokyo")), sent)
    }

    @Test
    fun `Close leaves the zone as it was, so no swipe is needed`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults("", listOf(LONDON, TOKYO))))
        sent.clear()
        compose.onNodeWithText("Close").performClick()

        assertEquals(listOf<Any>("closeDialog"), sent)
    }

    @Test
    fun `Close shows with no zone found too`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults("mars", emptyList())))
        sent.clear()
        compose.onNodeWithText("Close").performClick()

        assertEquals(listOf<Any>("closeDialog"), sent)
    }

    @Test
    fun `a search with no zone says what was searched for`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE, zones = ZoneResults("mars", emptyList())))

        compose.onNodeWithText("No time zone matches “mars”").assertExists()
    }

    @Test
    fun `the search field is named by its label`() {
        show(loaded.copy(dialog = SettingsDialog.ZONE))

        compose.onNodeWithTag(SettingsTags.ZONE_SEARCH).assertTextContains("Search time zones")
    }

    @Test
    @Config(qualifiers = "de-w411dp-h4300dp-xhdpi")
    fun `at the largest text in German a switch goes under its words`() {
        show(loaded, fontScale = 2f)

        val row = compose.onNodeWithTag(SettingsTags.QUIET_HOURS).getUnclippedBoundsInRoot()
        val words = compose.onAllNodes(hasLayout and inQuietHours, useUnmergedTree = true)
        words.assertCountEquals(2)
        // Under the last line: the 8 dp gap, the 32 dp switch and the row's 12 dp padding.
        assertTrue(row.bottom - words[1].getUnclippedBoundsInRoot().bottom >= 52.dp)
    }

    @Test
    @Config(qualifiers = "de-w411dp-h4300dp-xhdpi")
    fun `at the largest text in German no line is cut off`() {
        show(loaded, fontScale = 2f)

        val cut = compose.onAllNodes(hasLayout, useUnmergedTree = true).fetchSemanticsNodes().map { node ->
            layoutOf(node.config[SemanticsActions.GetTextLayoutResult].action)
        }.filter { layout ->
            layout.multiParagraph.height > layout.size.height + 1 ||
                widest(layout) > layout.size.width + 1
        }
        assertEquals(emptyList<String>(), cut.map { layout -> layout.layoutInput.text.text })
    }

    private fun widest(layout: TextLayoutResult): Float = (0..<layout.lineCount).maxOf(layout::getLineRight)

    @Test
    @Config(qualifiers = "de-w411dp-h914dp-xhdpi")
    fun `at the largest text in German a time is typed and saved`() {
        show(loaded.copy(dialog = SettingsDialog.ENDS), fontScale = 2f)
        assertEquals(2, count(SemanticsMatcher.keyIsDefined(SemanticsActions.SetText)))
        compose.onNodeWithText("Speichern").performClick()

        assertEquals(listOf<Any>("closeDialog", SettingsChange.End(LocalTime.of(7, 0))), sent)
    }

    @Test
    fun `the back arrow and a link are 48 dp or taller`() {
        show(loaded)

        compose.onNodeWithContentDescription("Back to Now").assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag(SettingsTags.DEVICES).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag(SettingsTags.SIGN_OUT).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag(SettingsTags.PRIVACY_POLICY).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag(SettingsTags.DELETE_ACCOUNT).assertHeightIsAtLeast(48.dp)
    }

    private val hasLayout = SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult)

    private val inQuietHours = hasAnyAncestor(hasTestTag(SettingsTags.QUIET_HOURS))

    private fun count(matcher: SemanticsMatcher): Int = compose.onAllNodes(matcher).fetchSemanticsNodes().size

    private fun colorOf(text: String) = layoutOf(
        compose.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode()
            .config[SemanticsActions.GetTextLayoutResult].action
    ).layoutInput.style.color

    private fun layoutOf(read: ((MutableList<TextLayoutResult>) -> Boolean)?): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        checkNotNull(read)(layouts)
        return layouts.single()
    }

    private fun show(state: SettingsUiState, is24Hour: Boolean = true, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        val actions = SettingsActions(
            back = { sent += "back" },
            change = { change -> sent += change },
            open = { dialog -> sent += dialog },
            closeDialog = { sent += "closeDialog" },
            closeNotice = { sent += "closeNotice" },
            searchZones = { query, locale -> sent += query to locale },
            retry = { sent += "retry" },
            signOut = { sent += "signOut" },
            openNotificationSettings = { sent += "sounds" },
            openDevices = { sent += "devices" },
            openPrivacyPolicy = { sent += "privacy policy" },
            openDeleteAccount = { sent += "delete account" }
        )
        val clock = SettingsClock(is24Hour, TimeZone.getTimeZone("Europe/London"))
        compose.setContent {
            StrideTheme(darkTheme = false) {
                colors = StrideTheme.colors
                SettingsScreen(state, actions, clock)
            }
        }
    }

    private companion object {
        val LONDON = ZoneChoice("Europe/London", "London", "United Kingdom Time")
        val TOKYO = ZoneChoice("Asia/Tokyo", "Tokyo", "Japan Time")
    }
}
