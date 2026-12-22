package com.stridelikeaboss.core.auth

import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.InvalidKeyException
import java.security.Key
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.KeyStoreException
import java.security.KeyStoreSpi
import java.security.PrivateKey
import java.security.ProviderException
import java.security.PublicKey
import java.security.Signature
import java.security.UnrecoverableKeyException
import java.security.cert.Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import java.util.Collections
import java.util.Date
import java.util.Enumeration
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The approval signer with a software P-256 key standing in for the Keystore
 * and a fake prompt. The challenge is read from the shared fixture
 * (mobile/shared/fixtures/createMyReviewApprovalChallenge.json), and the
 * signing string it must give is written out, as the server builds it.
 */
@RunWith(AndroidJUnit4::class)
class ApprovalSignerTest {
    private val pair: KeyPair = KeyPairGenerator.getInstance("EC")
        .apply { initialize(ECGenParameterSpec("secp256r1")) }
        .generateKeyPair()
    private val events = mutableListOf<String>()
    private val prompt = ApprovalPrompt("Approve W2701", "Moves it to Done", "Lets 3 waiting tasks start", "Cancel")

    @Test
    fun `signs the canonical payload the server expects`() = runTest {
        val outcome = signer(FakeKeys(::ready)).sign(prompt, signIn(), challenge())

        val approval = (outcome as ApprovalOutcome.Signed).approval
        assertEquals(4812, approval.taskId)
        assertEquals(NONCE, approval.nonce)
        assertEquals("2026-11-18T09:30:00Z", approval.reviewRequestedAt)
        assertTrue("the fixture's signing string verifies", verifies(FIXTURE_SIGNING_STRING, approval.signature))
        assertEquals(listOf("challenge", "unlock"), events)
    }

    @Test
    fun `the signing string has five lines and no trailing line feed`() {
        val payload = ApprovalPayload.of(fixtureChallenge())!!

        assertEquals(FIXTURE_SIGNING_STRING, payload.signingString)
        assertEquals(5, payload.signingString.split("\n").size)
        assertFalse(payload.signingString.endsWith("\n"))
        assertTrue(FIXTURE_SIGNING_STRING.encodeToByteArray().contentEquals(payload.bytes))
    }

    @Test
    fun `a task with no review_requested_at signs an empty fourth line`() {
        val payload = ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = ""))!!

        assertEquals("stride-approval-v1\n$NONCE\n4812\n\napprove", payload.signingString)
    }

    @Test
    fun `a nonce may hold every base64url character`() {
        val payload = ApprovalPayload.of(fixtureChallenge(nonce = "AZaz09-_"))

        assertEquals("stride-approval-v1\nAZaz09-_\n4812\n2026-11-18T09:30:00Z\napprove", payload?.signingString)
    }

    @Test
    fun `the signature is unpadded base64url DER`() = runTest {
        val outcome = signer(FakeKeys(::ready)).sign(prompt, signIn(), challenge())

        val signature = (outcome as ApprovalOutcome.Signed).approval.signature
        assertTrue("base64url with no padding", signature.matches(Regex("[A-Za-z0-9_-]+")))
        val der = Base64.getUrlDecoder().decode(signature)
        assertEquals("a DER SEQUENCE", 0x30, der[0].toInt())
        assertEquals("its length covers the rest", der.size - 2, der[1].toInt())
    }

    @Test
    fun `a cancelled biometric returns cancelled, not an error`() = runTest {
        val unlocker = FakeUnlocker(UnlockResult.Cancelled)

        val outcome = signer(FakeKeys(::ready), unlocker).sign(prompt, signIn(), challenge())

        assertSame(ApprovalOutcome.Cancelled, outcome)
    }

    @Test
    fun `a prompt failure is the outcome's failure`() = runTest {
        val unlocker = FakeUnlocker(UnlockResult.Failed(ApprovalFailure.LOCKED_OUT))

        val outcome = signer(FakeKeys(::ready), unlocker).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.LOCKED_OUT), outcome)
    }

    @Test
    fun `the prompt shows the text the app gave`() = runTest {
        val unlocker = FakeUnlocker()

        signer(FakeKeys(::ready), unlocker).sign(prompt, signIn(), challenge())

        assertEquals(prompt, unlocker.prompts.single())
    }

    @Test
    fun `no key yet asks for a sign-in before signing`() = runTest {
        val keys = FakeKeys({ KeyOpening.Missing }, ::ready)

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertTrue(outcome is ApprovalOutcome.Signed)
        assertEquals("a missing key is not deleted", listOf("signIn", "challenge", "unlock"), events)
    }

    @Test
    fun `an invalidated key asks for one new sign-in`() = runTest {
        val keys = FakeKeys({ KeyOpening.Invalidated }, ::ready)

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertTrue(outcome is ApprovalOutcome.Signed)
        assertEquals("the invalidated key is reset first", listOf("delete", "signIn", "challenge", "unlock"), events)
    }

    @Test
    fun `a key the new sign-in made that is invalidated too asks for no second sign-in`() = runTest {
        val keys = FakeKeys({ KeyOpening.Invalidated }, { KeyOpening.Invalidated })

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.KEY_UNUSABLE), outcome)
        assertEquals("one sign-in, and nothing fetched or asked", listOf("delete", "signIn"), events)
    }

    @Test
    fun `no key after the new sign-in is unusable`() = runTest {
        val keys = FakeKeys({ KeyOpening.Missing }, { KeyOpening.Missing })

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.KEY_UNUSABLE), outcome)
        assertEquals(listOf("signIn"), events)
    }

    @Test
    fun `a Keystore that refuses after the new sign-in fails`() = runTest {
        val keys = FakeKeys({ KeyOpening.Missing }, { KeyOpening.Unavailable })

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
        assertEquals(listOf("signIn"), events)
    }

    @Test
    fun `a stopped sign-in is a cancel`() = runTest {
        val outcome = signer(FakeKeys({ KeyOpening.Missing }))
            .sign(prompt, signIn(SignInResult.Failed(SignInError.CANCELLED)), challenge())

        assertSame(ApprovalOutcome.Cancelled, outcome)
        assertEquals(listOf("signIn"), events)
    }

    @Test
    fun `a failed sign-in says why`() = runTest {
        val outcome = signer(FakeKeys({ KeyOpening.Invalidated }))
            .sign(prompt, signIn(SignInResult.Failed(SignInError.NETWORK)), challenge())

        assertEquals(ApprovalOutcome.SignInFailed(SignInError.NETWORK), outcome)
        assertEquals(listOf("delete", "signIn"), events)
    }

    @Test
    fun `a Keystore that refuses for now keeps the key and asks for no sign-in`() = runTest {
        val keys = FakeKeys({ KeyOpening.Unavailable })

        val outcome = signer(keys).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
        assertEquals("nothing deleted, signed in or asked", emptyList<String>(), events)
    }

    @Test
    fun `a challenge it cannot sign is refused before the prompt`() = runTest {
        val outcome = signer(FakeKeys(::ready)).sign(prompt, signIn(), challenge(fixtureChallenge(nonce = "a=b")))

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.INVALID_CHALLENGE), outcome)
        assertEquals(listOf("challenge"), events)
    }

    @Test
    fun `an error fetching the challenge is passed on`() = runTest {
        val conflict = IOException("409")

        val thrown = try {
            signer(FakeKeys(::ready)).sign(prompt, signIn()) { throw conflict }
            null
        } catch (e: IOException) {
            e
        }

        assertSame(conflict, thrown)
    }

    @Test
    fun `a signature the Keystore will not finish fails`() = runTest {
        // A Signature never initialised for signing throws SignatureException from update.
        val unlocker = FakeUnlocker(UnlockResult.Unlocked(Signature.getInstance("SHA256withECDSA")))

        val outcome = signer(FakeKeys(::ready), unlocker).sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
    }

    @Test
    fun `a Keystore that refuses the signing fails`() = runTest {
        val refusing = RefusingSignature().apply { initSign(pair.private) }

        val outcome = signer(FakeKeys(::ready), FakeUnlocker(UnlockResult.Unlocked(refusing)))
            .sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
    }

    @Test
    fun `a signature in the wrong state fails`() = runTest {
        val refusing = RefusingSignature { IllegalStateException("not ready") }.apply { initSign(pair.private) }

        val outcome = signer(FakeKeys(::ready), FakeUnlocker(UnlockResult.Unlocked(refusing)))
            .sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
    }

    @Test
    fun `a signature that refuses an argument fails`() = runTest {
        val refusing = RefusingSignature { IllegalArgumentException("refused") }.apply { initSign(pair.private) }

        val outcome = signer(FakeKeys(::ready), FakeUnlocker(UnlockResult.Unlocked(refusing)))
            .sign(prompt, signIn(), challenge())

        assertEquals(ApprovalOutcome.Failed(ApprovalFailure.FAILED), outcome)
    }

    @Test
    fun `a cancel while signing stays a cancel`() = runTest {
        val refusing = RefusingSignature { CancellationException("left") }.apply { initSign(pair.private) }

        val thrown = try {
            signer(FakeKeys(::ready), FakeUnlocker(UnlockResult.Unlocked(refusing))).sign(prompt, signIn(), challenge())
            null
        } catch (e: CancellationException) {
            e
        }

        // withContext hands back a copy of the exception, so the message identifies it.
        assertEquals("left", thrown?.message)
    }

    @Test
    fun `a prompt that succeeded with the signature unlocked it`() {
        val signature = Signature.getInstance("SHA256withECDSA")

        assertSame(signature, (unlockedWith(signature) as UnlockResult.Unlocked).signature)
    }

    @Test
    fun `a prompt that succeeded without the signature fails`() {
        assertEquals(UnlockResult.Failed(ApprovalFailure.FAILED), unlockedWith(null))
    }

    @Test
    fun `nothing that holds a secret prints it`() {
        val approval = SignedApproval(4812, NONCE, "2026-11-18T09:30:00Z", "MEUCIQ")

        assertEquals("SignedApproval(redacted)", approval.toString())
        assertEquals("Signed(redacted)", ApprovalOutcome.Signed(approval).toString())
        assertEquals("ApprovalChallenge(redacted)", fixtureChallenge().toString())
        assertEquals("ApprovalPayload(redacted)", ApprovalPayload.of(fixtureChallenge()).toString())
        assertEquals("Unlocked(redacted)", UnlockResult.Unlocked(Signature.getInstance("SHA256withECDSA")).toString())
    }

    @Test
    fun `a key the Keystore invalidated asks for a sign-in even when the refusal looks passing`() {
        assertSame(KeyOpening.Invalidated, keyOpeningAfter(KeyPermanentlyInvalidatedException(), { true }))
    }

    @Test
    fun `a key waiting for the person is kept`() {
        assertSame(KeyOpening.Unavailable, keyOpeningAfter(UserNotAuthenticatedException(), never))
    }

    @Test
    fun `a key the Keystore can no longer use asks for a sign-in`() {
        assertSame(KeyOpening.Invalidated, keyOpeningAfter(InvalidKeyException("gone"), never))
    }

    @Test
    fun `a refusal that may pass keeps the key`() {
        val refusal = InvalidKeyException("busy", IllegalStateException("busy"))

        assertSame(KeyOpening.Unavailable, keyOpeningAfter(refusal, { true }))
    }

    @Test
    fun `a Keystore error about no key keeps it`() {
        assertSame(KeyOpening.Unavailable, keyOpeningAfter(KeyStoreException("no provider"), never))
    }

    @Test
    fun `no stored key is missing`() {
        val source = KeystoreApprovalKeySource({ KeyStore.getInstance("PKCS12").apply { load(null) } }, never)

        assertSame(KeyOpening.Missing, source.open())
    }

    @Test
    fun `a Keystore that will not load is unavailable`() {
        val source = KeystoreApprovalKeySource({ throw KeyStoreException("no provider") }, never)

        assertSame(KeyOpening.Unavailable, source.open())
    }

    @Test
    fun `a Keystore that refuses the call is unavailable`() {
        val source = KeystoreApprovalKeySource({ throw ProviderException("busy") }, never)

        assertSame(KeyOpening.Unavailable, source.open())
    }

    @Test
    fun `a Keystore in the wrong state is unavailable`() {
        val source = KeystoreApprovalKeySource({ throw IllegalStateException("not ready") }, never)

        assertSame(KeyOpening.Unavailable, source.open())
    }

    @Test
    fun `a Keystore that refuses an argument is unavailable`() {
        val source = KeystoreApprovalKeySource({ throw IllegalArgumentException("refused") }, never)

        assertSame(KeyOpening.Unavailable, source.open())
    }

    @Test
    fun `a cancel while the key opens stays a cancel`() {
        val cancel = CancellationException("left")
        val source = KeystoreApprovalKeySource({ throw cancel }, never)

        val thrown = try {
            source.open()
            null
        } catch (e: CancellationException) {
            e
        }

        assertSame(cancel, thrown)
    }

    @Test
    fun `a delete the Keystore takes says the key is gone`() {
        val source = KeystoreApprovalKeySource({ KeyStore.getInstance("PKCS12").apply { load(null) } }, never)

        assertTrue(source.delete())
    }

    // Each delete test turns a thrown failure into an assertion here, so it fails as this test's own.
    @Test
    fun `a Keystore that will not load leaves the key for the new sign-in`() {
        val source = KeystoreApprovalKeySource({ throw KeyStoreException("no provider") }, never)

        try {
            assertFalse(source.delete())
        } catch (e: IOException) {
            throw AssertionError("the delete threw", e)
        }
    }

    @Test
    fun `a Keystore that refuses the delete leaves the key for the new sign-in`() {
        // An unloaded store refuses every entry call with a KeyStoreException.
        val source = KeystoreApprovalKeySource({ KeyStore.getInstance("PKCS12") }, never)

        try {
            assertFalse(source.delete())
        } catch (e: KeyStoreException) {
            throw AssertionError("the delete threw", e)
        }
    }

    @Test
    fun `a Keystore that refuses the call leaves the key for the new sign-in`() {
        val source = KeystoreApprovalKeySource({ throw ProviderException("busy") }, never)

        try {
            assertFalse(source.delete())
        } catch (e: ProviderException) {
            throw AssertionError("the delete threw", e)
        }
    }

    @Test
    fun `a Keystore in the wrong state leaves the key for the new sign-in`() {
        val source = KeystoreApprovalKeySource({ throw IllegalStateException("not ready") }, never)

        try {
            assertFalse(source.delete())
        } catch (e: IllegalStateException) {
            throw AssertionError("the delete threw", e)
        }
    }

    @Test
    fun `a Keystore that refuses an argument leaves the key for the new sign-in`() {
        val source = KeystoreApprovalKeySource({ throw IllegalArgumentException("refused") }, never)

        try {
            assertFalse(source.delete())
        } catch (e: IllegalArgumentException) {
            throw AssertionError("the delete threw", e)
        }
    }

    @Test
    fun `a cancel while the key is deleted stays a cancel`() {
        val cancel = CancellationException("left")
        val source = KeystoreApprovalKeySource({ throw cancel }, never)

        val thrown = try {
            source.delete()
            null
        } catch (e: CancellationException) {
            e
        }

        assertSame(cancel, thrown)
    }

    @Test
    fun `a stored key the Keystore can no longer recover asks for a sign-in`() {
        val source = KeystoreApprovalKeySource({ UnrecoverableKeyStore().apply { load(null) } }, never)

        assertSame(KeyOpening.Invalidated, source.open())
    }

    @Test
    fun `the prompt from Android 11 offers the screen lock and no Cancel button`() {
        val info = promptInfo(prompt, 30)

        assertEquals(BIOMETRIC_STRONG or DEVICE_CREDENTIAL, info.allowedAuthenticators)
        assertEquals("", info.negativeButtonText.toString())
        assertEquals("Approve W2701", info.title.toString())
        assertEquals("Moves it to Done", info.subtitle.toString())
        assertEquals("Lets 3 waiting tasks start", info.description.toString())
    }

    @Test
    fun `the prompt on Android 10 asks for a strong biometric with a Cancel button`() {
        val info = promptInfo(prompt, 29)

        assertEquals(BIOMETRIC_STRONG, info.allowedAuthenticators)
        assertEquals("Cancel", info.negativeButtonText.toString())
    }

    @Test
    fun `an empty nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "")))
    }

    @Test
    fun `padding in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "abc=")))
    }

    @Test
    fun `a plus in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "a+b")))
    }

    @Test
    fun `a slash in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "a/b")))
    }

    @Test
    fun `a space in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "a b")))
    }

    @Test
    fun `a line feed in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "a\nb")))
    }

    @Test
    fun `a letter outside ASCII in the nonce is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(nonce = "café")))
    }

    @Test
    fun `task id 0 is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(taskId = 0)))
    }

    @Test
    fun `a negative task id is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(taskId = -1)))
    }

    @Test
    fun `a line feed in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\napprove")))
    }

    @Test
    fun `a carriage return in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\r")))
    }

    @Test
    fun `a next line in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\u0085")))
    }

    @Test
    fun `a line separator in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\u2028")))
    }

    @Test
    fun `a paragraph separator in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\u2029")))
    }

    @Test
    fun `a vertical tab in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\u000B")))
    }

    @Test
    fun `a form feed in review_requested_at is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(reviewRequestedAt = "2026\u000C")))
    }

    @Test
    fun `another signing version is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(signingVersion = "stride-approval-v2")))
    }

    @Test
    fun `another decision is refused`() {
        assertNull(ApprovalPayload.of(fixtureChallenge(decision = "request_changes")))
    }

    @Test
    fun `a prompt the person closed is a cancel`() {
        assertSame(UnlockResult.Cancelled, unlockResult(BiometricPrompt.ERROR_USER_CANCELED))
    }

    @Test
    fun `the Cancel button is a cancel`() {
        assertSame(UnlockResult.Cancelled, unlockResult(BiometricPrompt.ERROR_NEGATIVE_BUTTON))
    }

    @Test
    fun `a prompt the system closed is a cancel`() {
        assertSame(UnlockResult.Cancelled, unlockResult(BiometricPrompt.ERROR_CANCELED))
    }

    @Test
    fun `no screen lock says so`() {
        val result = unlockResult(BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL)

        assertEquals(UnlockResult.Failed(ApprovalFailure.SCREEN_LOCK_NOT_SET), result)
    }

    @Test
    fun `no biometric says so`() {
        assertEquals(
            UnlockResult.Failed(ApprovalFailure.BIOMETRIC_NOT_SET),
            unlockResult(BiometricPrompt.ERROR_NO_BIOMETRICS)
        )
    }

    @Test
    fun `a lockout says so`() {
        assertEquals(UnlockResult.Failed(ApprovalFailure.LOCKED_OUT), unlockResult(BiometricPrompt.ERROR_LOCKOUT))
    }

    @Test
    fun `a lockout for good says so`() {
        val result = unlockResult(BiometricPrompt.ERROR_LOCKOUT_PERMANENT)

        assertEquals(UnlockResult.Failed(ApprovalFailure.LOCKED_OUT), result)
    }

    @Test
    fun `a timeout fails`() {
        assertEquals(UnlockResult.Failed(ApprovalFailure.FAILED), unlockResult(BiometricPrompt.ERROR_TIMEOUT))
    }

    @Test
    fun `no sensor fails`() {
        assertEquals(UnlockResult.Failed(ApprovalFailure.FAILED), unlockResult(BiometricPrompt.ERROR_HW_NOT_PRESENT))
    }

    private fun TestScope.signer(
        keys: ApprovalKeySource,
        unlocker: BiometricUnlocker = FakeUnlocker()
    ): ApprovalSigner = ApprovalSigner(keys, unlocker, StandardTestDispatcher(testScheduler))

    private fun ready(): KeyOpening = KeyOpening.Ready(
        Signature.getInstance("SHA256withECDSA").apply {
            initSign(pair.private)
        }
    )

    private fun signIn(result: SignInResult = SignInResult.SignedIn): suspend () -> SignInResult = {
        events += "signIn"
        result
    }

    private fun challenge(value: ApprovalChallenge = fixtureChallenge()): suspend () -> ApprovalChallenge = {
        events += "challenge"
        value
    }

    private fun verifies(text: String, signature: String): Boolean = Signature.getInstance("SHA256withECDSA").run {
        initVerify(pair.public)
        update(text.encodeToByteArray())
        verify(Base64.getUrlDecoder().decode(signature))
    }

    /** A signature the Keystore refuses mid-way, as `android.security.KeyStoreException` arrives wrapped. */
    private class RefusingSignature(private val refusal: () -> RuntimeException = { ProviderException("refused") }) :
        Signature("SHA256withECDSA") {
        override fun engineInitSign(privateKey: PrivateKey) = Unit

        override fun engineInitVerify(publicKey: PublicKey) = Unit

        override fun engineUpdate(b: Byte): Unit = throw refusal()

        override fun engineUpdate(b: ByteArray, off: Int, len: Int): Unit = throw refusal()

        override fun engineSign(): ByteArray = throw refusal()

        override fun engineVerify(sigBytes: ByteArray): Boolean = false

        @Deprecated("Signature's own deprecation")
        override fun engineSetParameter(param: String, value: Any) = Unit

        @Deprecated("Signature's own deprecation")
        override fun engineGetParameter(param: String): Any? = null
    }

    /** A store holding the approval key that throws `UnrecoverableKeyException` on reading it. */
    private class UnrecoverableKeyStore : KeyStore(UnrecoverableKeySpi(), null, "unrecoverable")

    private class UnrecoverableKeySpi : KeyStoreSpi() {
        override fun engineLoad(stream: InputStream?, password: CharArray?) = Unit

        override fun engineGetKey(alias: String, password: CharArray?): Key = throw UnrecoverableKeyException("gone")

        override fun engineContainsAlias(alias: String): Boolean = alias == ApprovalKeySpec.ALIAS

        override fun engineGetCertificateChain(alias: String): Array<Certificate>? = null

        override fun engineGetCertificate(alias: String): Certificate? = null

        override fun engineGetCreationDate(alias: String): Date? = null

        override fun engineSetKeyEntry(alias: String, key: Key, password: CharArray?, chain: Array<Certificate>?) =
            throw UnsupportedOperationException()

        override fun engineSetKeyEntry(alias: String, key: ByteArray, chain: Array<Certificate>?) =
            throw UnsupportedOperationException()

        override fun engineSetCertificateEntry(alias: String, cert: Certificate) = throw UnsupportedOperationException()

        override fun engineDeleteEntry(alias: String) = throw UnsupportedOperationException()

        override fun engineAliases(): Enumeration<String> = Collections.enumeration(listOf(ApprovalKeySpec.ALIAS))

        override fun engineSize(): Int = 1

        override fun engineIsKeyEntry(alias: String): Boolean = engineContainsAlias(alias)

        override fun engineIsCertificateEntry(alias: String): Boolean = false

        override fun engineGetCertificateAlias(cert: Certificate): String? = null

        override fun engineStore(stream: OutputStream?, password: CharArray?) = throw UnsupportedOperationException()
    }

    /** Hands each opening in turn to the signer, and fails a test that opens once more. */
    private inner class FakeKeys(vararg openings: () -> KeyOpening) : ApprovalKeySource {
        private val queue = ArrayDeque(openings.toList())

        override fun open(): KeyOpening =
            queue.removeFirstOrNull()?.invoke() ?: throw AssertionError("opened once more")

        override fun delete(): Boolean {
            events += "delete"
            return true
        }
    }

    /** Unlocks as told; by default as the person would, handing the signature back. */
    private inner class FakeUnlocker(private val result: UnlockResult? = null) : BiometricUnlocker {
        val prompts = mutableListOf<ApprovalPrompt>()

        override suspend fun unlock(signature: Signature, prompt: ApprovalPrompt): UnlockResult {
            events += "unlock"
            prompts += prompt
            return result ?: UnlockResult.Unlocked(signature)
        }
    }

    private companion object {
        const val NONCE = "EXAMPLE-approval-nonce-for-previews-only"
        const val FIXTURE_SIGNING_STRING = "stride-approval-v1\n$NONCE\n4812\n2026-11-18T09:30:00Z\napprove"
        val never: (Throwable) -> Boolean = { false }
    }
}

/** The shared fixture's challenge, read from the file the build names, so a changed fixture fails here. */
private val sharedChallenge: JSONObject = JSONObject(
    File(System.getProperty("stride.approvalChallengeFixture") ?: error("stride.approvalChallengeFixture is not set"))
        .readText()
).getJSONObject("data")

private fun fixtureChallenge(
    nonce: String = sharedChallenge.getString("nonce"),
    taskId: Int = sharedChallenge.getInt("task_id"),
    reviewRequestedAt: String = sharedChallenge.getString("review_requested_at"),
    decision: String = sharedChallenge.getString("decision"),
    signingVersion: String = sharedChallenge.getString("signing_version")
): ApprovalChallenge = ApprovalChallenge(nonce, taskId, reviewRequestedAt, decision, signingVersion)
