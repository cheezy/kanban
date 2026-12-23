package com.stridelikeaboss.core.auth

import android.app.KeyguardManager
import android.content.Context
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import androidx.fragment.app.FragmentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyStore
import java.security.Signature
import java.util.Base64
import kotlinx.coroutines.async
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The approval signer against the device's own Keystore and BiometricPrompt.
 * The key needs a screen lock, so a test that makes one sets a PIN and enters
 * it on the prompt itself; every test leaves no PIN and no key.
 */
// camelCase names: D8 refuses spaces in method names below API 30, and min SDK is 28.
@RunWith(AndroidJUnit4::class)
class ApprovalKeyTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val prompt = ApprovalPrompt("Approve W4812", null, null, "Cancel")
    private var pinSet = false

    @Before
    fun startWithNoScreenLockAndNoKey() {
        // A device that came with a screen lock is someone's own: the tests would have to remove it.
        assumeFalse(context.getSystemService(KeyguardManager::class.java).isDeviceSecure)
        keyStore().deleteEntry(ApprovalKeySpec.ALIAS)
    }

    @After
    fun leaveNoScreenLockAndNoKey() {
        keyStore().deleteEntry(ApprovalKeySpec.ALIAS)
        if (pinSet) shell("locksettings clear --old $PIN")
    }

    @Test
    fun signsWithTheKeystoreKeyMadeAtSignInAfterThePersonAuthenticates() = runTest {
        // Android 9 and 10 cannot unlock this key with a PIN, and the emulator has no finger to give.
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        setPin()
        val dispatcher = StandardTestDispatcher(testScheduler)
        val maker = KeystoreApprovalKeyMaker(context, dispatcher)
        var signIns = 0
        ActivityScenario.launch(FragmentActivity::class.java).use { scenario ->
            lateinit var activity: FragmentActivity
            scenario.onActivity { activity = it }
            val signer = ApprovalSigner(BiometricPromptUnlocker(activity), dispatcher)
            assertTrue("the activity took the focus", settles { hasFocus(scenario) })

            val signing = async {
                signer.sign(prompt, signIn = {
                    signIns += 1
                    maker.makeKey()
                    SignInResult.SignedIn
                }) { fixtureChallenge() }
            }
            assertTrue("the prompt slid into place", settles(::promptInPlace))
            assertTrue("the PIN was entered", enterPin())
            assertTrue("the signing ended", settles { signing.isCompleted })
            val outcome = signing.await()

            val approval = (outcome as ApprovalOutcome.Signed).approval
            assertEquals("one sign-in made the key", 1, signIns)
            assertEquals(4812, approval.taskId)
            assertTrue("the stored key's public half verifies it", verifies(approval.signature))
        }
    }

    @Test
    fun aCancelWhileThePromptShowsClosesIt() = runTest {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        setPin()
        val dispatcher = StandardTestDispatcher(testScheduler)
        KeystoreApprovalKeyMaker(context, dispatcher).makeKey()
        ActivityScenario.launch(FragmentActivity::class.java).use { scenario ->
            lateinit var activity: FragmentActivity
            scenario.onActivity { activity = it }
            val signer = ApprovalSigner(BiometricPromptUnlocker(activity), dispatcher)
            assertTrue("the activity took the focus", settles { hasFocus(scenario) })
            val promptShows = {
                var shows = false
                scenario.onActivity { shows = it.supportFragmentManager.findFragmentByTag(PROMPT_TAG) != null }
                shows
            }

            val signing = async {
                signer.sign(prompt, signIn = { error("a stored key needs no sign-in") }) { fixtureChallenge() }
            }
            assertTrue("the prompt showed", settles(promptShows))
            signing.cancel()

            assertTrue("the prompt closed", settles { !promptShows() })
            assertTrue("the signing ended", settles { signing.isCompleted })
        }
    }

    @Test
    fun aRotationWhileThePromptShowsStillEndsTheSigning() = runTest {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        setPin()
        val dispatcher = StandardTestDispatcher(testScheduler)
        KeystoreApprovalKeyMaker(context, dispatcher).makeKey()
        ActivityScenario.launch(FragmentActivity::class.java).use { scenario ->
            lateinit var activity: FragmentActivity
            scenario.onActivity { activity = it }
            val signer = ApprovalSigner(BiometricPromptUnlocker(activity), dispatcher)
            assertTrue("the activity took the focus", settles { hasFocus(scenario) })

            val signing = async {
                signer.sign(prompt, signIn = { error("a stored key needs no sign-in") }) { fixtureChallenge() }
            }
            assertTrue("the prompt slid into place", settles(::promptInPlace))
            scenario.recreate()
            assertTrue("the prompt is still up after the rotation", settles(::promptInPlace))
            assertTrue("the PIN was entered", enterPin())

            assertTrue("the signing ended", settles { signing.isCompleted })
            val approval = (signing.await() as ApprovalOutcome.Signed).approval
            assertTrue("the stored key's public half verifies it", verifies(approval.signature))
        }
    }

    @Test
    fun aSignatureThePersonDidNotUnlockIsRefused() = runTest {
        // On Android 9 and 10 the key asks for a biometric, which the emulator cannot enrol.
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        setPin()
        val dispatcher = StandardTestDispatcher(testScheduler)
        KeystoreApprovalKeyMaker(context, dispatcher).makeKey()
        val skipsThePrompt = BiometricUnlocker { signature, _ -> UnlockResult.Unlocked(signature) }

        val outcome = ApprovalSigner(skipsThePrompt, dispatcher)
            .sign(prompt, signIn = { error("a stored key needs no sign-in") }) { fixtureChallenge() }

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
    }

    @Test
    fun noKeyAsksForASignInAndAStoppedOneIsACancel() = runTest {
        var signIns = 0
        val neverShown = BiometricUnlocker { _, _ -> error("no key, so no prompt") }

        val outcome = ApprovalSigner(neverShown, StandardTestDispatcher(testScheduler)).sign(prompt, signIn = {
            signIns += 1
            SignInResult.Failed(SignInError.CANCELLED)
        }) { error("no key, so no challenge") }

        assertSame(ApprovalOutcome.Cancelled, outcome)
        assertEquals(1, signIns)
        assertFalse(keyStore().containsAlias(ApprovalKeySpec.ALIAS))
    }

    /** Lets the signing coroutine, the main thread and the system run until [done] holds or time runs out. */
    private suspend fun settles(done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + SETTLE_MILLIS
        while (!done() && SystemClock.uptimeMillis() < deadline) {
            yield()
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            // A shell round trip gives the system's own windows real time to move, with no sleep.
            shell("true")
        }
        return done()
    }

    private fun hasFocus(scenario: ActivityScenario<FragmentActivity>): Boolean {
        var focused = false
        scenario.onActivity { focused = it.hasWindowFocus() }
        return focused
    }

    /** The prompt's node with the id [name], when the prompt is the active window. */
    private fun promptNode(name: String): AccessibilityNodeInfo? =
        InstrumentationRegistry.getInstrumentation().uiAutomation.rootInActiveWindow
            ?.let { root -> nodes(root).firstOrNull { it.viewIdResourceName == name } }

    /**
     * Enters the PIN once through accessibility, since a wrong one counts against the device:
     * Android 15's prompt takes it in a text field, and Android 17's on a pad of its own.
     */
    private fun enterPin(): Boolean =
        promptNode(PIN_FIELD)?.let(::typePin) ?: promptNode(ENTER_KEY)?.parent?.let(::pressPin) ?: false

    private fun typePin(field: AccessibilityNodeInfo): Boolean {
        val pin = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, PIN)
        }
        return field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, pin) &&
            field.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
    }

    private fun pressPin(pad: AccessibilityNodeInfo): Boolean {
        val keys = nodes(pad).toList()
        val digits = PIN.mapNotNull { digit -> keys.firstOrNull { it.text?.toString() == digit.toString() } }
        val enter = keys.firstOrNull { it.viewIdResourceName == ENTER_KEY }
        if (digits.size != PIN.length || enter == null) return false
        return (digits + enter).all { press(it) }
    }

    private fun nodes(root: AccessibilityNodeInfo): Sequence<AccessibilityNodeInfo> = sequence {
        yield(root)
        for (index in 0 until root.childCount) root.getChild(index)?.let { yieldAll(nodes(it)) }
    }

    private fun press(key: AccessibilityNodeInfo): Boolean = generateSequence(key) { it.parent }
        .take(PRESS_DEPTH)
        .plus((0 until key.childCount).mapNotNull(key::getChild))
        .firstOrNull { it.isClickable }
        ?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true

    /** The prompt slides its panel up from below the screen, and reads a press before the panel is in place as a cancel. */
    private fun promptInPlace(): Boolean {
        val root = InstrumentationRegistry.getInstrumentation().uiAutomation.rootInActiveWindow ?: return false
        val panel = nodes(root).firstOrNull { it.viewIdResourceName == PANEL } ?: return false
        val screen = context.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
        val bounds = Rect().also(panel::getBoundsInScreen)
        return !bounds.isEmpty && screen.contains(bounds)
    }

    private fun setPin() {
        shell("locksettings set-pin $PIN")
        pinSet = true
    }

    private fun shell(command: String): String {
        val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).use { it.readBytes().decodeToString() }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(ApprovalKeySpec.PROVIDER).apply { load(null) }

    private fun verifies(signature: String): Boolean = Signature.getInstance("SHA256withECDSA").run {
        initVerify(keyStore().getCertificate(ApprovalKeySpec.ALIAS).publicKey)
        update(SIGNING_STRING.encodeToByteArray())
        verify(Base64.getUrlDecoder().decode(signature))
    }

    /** The shared fixture's challenge, which the build puts in this test APK's assets. */
    private fun fixtureChallenge(): ApprovalChallenge {
        val text = InstrumentationRegistry.getInstrumentation().context.assets
            .open("createMyReviewApprovalChallenge.json").use { it.readBytes().decodeToString() }
        val data = JSONObject(text).getJSONObject("data")
        return ApprovalChallenge(
            data.getString("nonce"),
            data.getInt("task_id"),
            data.getString("review_requested_at"),
            data.getString("decision"),
            data.getString("signing_version")
        )
    }

    private companion object {
        const val PIN = "1357"
        const val SETTLE_MILLIS = 10_000L
        const val PRESS_DEPTH = 3

        /** The Enter key of the PIN pad the prompt draws on API 37. */
        const val ENTER_KEY = "com.android.systemui:id/key_enter"

        /** The text field the prompt takes the PIN in on API 35. */
        const val PIN_FIELD = "com.android.systemui:id/lockPassword"

        /** The panel the prompt slides up. */
        const val PANEL = "com.android.systemui:id/panel"

        const val NONCE = "EXAMPLE-approval-nonce-for-previews-only"
        const val SIGNING_STRING = "stride-approval-v1\n$NONCE\n4812\n2026-11-18T09:30:00Z\napprove"

        /** The tag biometric 1.4.0 gives the fragment that holds the prompt. */
        const val PROMPT_TAG = "androidx.biometric.internal.BiometricFragment"
    }
}
