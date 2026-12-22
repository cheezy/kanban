package com.stridelikeaboss.app

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * Reads the merged release manifest, which the app convention plugin builds
 * before this test runs and names in the `stride.releaseManifest` property.
 * The release build must answer the OAuth callback only as a verified App Link
 * on its one path, and register no custom URL scheme: a library that adds one
 * (AppAuth's redirect receiver does) fails here until it is removed. It must
 * also keep `allowBackup` false and name both backup rule files, which keep
 * the token store out of a backup and a device transfer, name the per-app
 * language list, whose locales LocaleConfigTest checks, and open no library's
 * component but the ones a system permission guards.
 */
class ReleaseManifestTest {
    private val text: String by lazy {
        val path = System.getProperty("stride.releaseManifest")
        assertNotNull("the app convention plugin passes the merged release manifest", path)
        File(path!!).readText()
    }

    private val manifest: Element by lazy {
        val factory = DocumentBuilderFactory.newInstance()
        factory.isNamespaceAware = true
        factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
        factory.newDocumentBuilder().parse(text.byteInputStream()).documentElement
    }

    @Test
    fun `the release merged manifest registers no custom scheme`() {
        val schemes = filters().flatMap { children(it, "data") }.mapNotNull { android(it, "scheme") }

        assertTrue("the callback filter is merged", schemes.isNotEmpty())
        assertEquals(listOf("https"), schemes.distinct())
        assertFalse("no placeholder is left unresolved", text.contains("\${"))
        assertFalse("no filter names the app scheme", text.contains(OAUTH_SCHEME_ATTRIBUTE))
    }

    @Test
    fun `Android manifest test - the intent filter is autoVerify and limited to the oauth callback`() {
        val callback = requireNotNull(component(CALLBACK_ACTIVITY)) { "the callback activity is merged" }

        val filter = children(callback, "intent-filter").single()
        assertEquals("true", android(filter, "autoVerify"))
        assertEquals(listOf(VIEW), children(filter, "action").map { android(it, "name") })
        assertEquals(
            setOf("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"),
            children(filter, "category").mapNotNull { android(it, "name") }.toSet()
        )
        val data = children(filter, "data").map { element -> DATA_ATTRIBUTES.associateWith { android(element, it) } }
        assertEquals(
            listOf(mapOf("scheme" to "https", "host" to "www.stridelikeaboss.com", "path" to "/oauth/callback")),
            data.map { attributes -> attributes.filterValues { it != null } }
        )
    }

    @Test
    fun `only the callback and the app's own pages open from a link`() {
        val opened = components().filter { component ->
            children(component, "intent-filter").any { filter ->
                children(filter, "action").any { android(it, "name") == VIEW }
            }
        }

        assertEquals(setOf(CALLBACK_ACTIVITY, LINK_ACTIVITY), opened.map { android(it, "name") }.toSet())
    }

    @Test
    fun `the release merged manifest turns backup off and names both backup rule files`() {
        val application = children(manifest, "application").single()

        assertEquals("false", android(application, "allowBackup"))
        assertEquals("@xml/data_extraction_rules", android(application, "dataExtractionRules"))
        assertEquals("@xml/backup_rules", android(application, "fullBackupContent"))
    }

    @Test
    fun `the release merged manifest names the per-app language list`() {
        val application = children(manifest, "application").single()

        assertEquals("@xml/locales_config", android(application, "localeConfig"))
    }

    @Test
    fun `the release merged manifest has no AppAuth activity`() {
        val components = children(manifest, "application").single().childElements().mapNotNull { android(it, "name") }

        assertTrue("the app's own activities are merged", components.contains(CALLBACK_ACTIVITY))
        assertEquals(emptyList<String>(), components.filter { it.startsWith("net.openid.appauth") })
    }

    @Test
    fun `the release merged manifest asks for the network, biometric and notification permissions only`() {
        val asked = children(manifest, "uses-permission").mapNotNull { android(it, "name") }.toSet()

        assertEquals(
            setOf(
                "android.permission.INTERNET",
                "android.permission.ACCESS_NETWORK_STATE",
                "android.permission.USE_BIOMETRIC",
                "android.permission.USE_FINGERPRINT",
                "android.permission.POST_NOTIFICATIONS",
                // Firebase's two: to receive a push, and to stay awake while it hands one over.
                "com.google.android.c2dm.permission.RECEIVE",
                "android.permission.WAKE_LOCK",
                // core:push's own: a token still to be deleted is not forgotten over a restart.
                "android.permission.RECEIVE_BOOT_COMPLETED",
                // WorkManager's, for work in the foreground, which the widget's never is.
                "android.permission.FOREGROUND_SERVICE",
                // androidx.core's own, which lets the app's receivers hear only the app.
                "com.stridelikeaboss.app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
            ),
            asked
        )
    }

    @Test
    fun `the release merged manifest starts no Firebase by itself`() {
        assertEquals(null, component(FIREBASE_INIT_PROVIDER))
    }

    @Test
    fun `the release merged manifest makes no push token before the app asks for one`() {
        val application = children(manifest, "application").single()
        val values = children(application, "meta-data").associate { android(it, "name") to android(it, "value") }

        assertEquals("false", values["firebase_messaging_auto_init_enabled"])
    }

    @Test
    fun `the release merged manifest keeps the push service to the app`() {
        val service = component(MESSAGING_SERVICE)

        assertNotNull("core:push's service is merged", service)
        assertEquals("false", android(service!!, "exported"))
    }

    @Test
    fun `the release merged manifest lets only Android run the job that deletes the push token`() {
        val job = component(DELETION_JOB)

        assertNotNull("core:push's job is merged", job)
        assertEquals("false", android(job!!, "exported"))
        assertEquals("android.permission.BIND_JOB_SERVICE", android(job, "permission"))
    }

    @Test
    fun `the release merged manifest keeps the widget's receiver to Android`() {
        val receiver = component(WIDGET_RECEIVER)

        assertNotNull("the widget's receiver is merged", receiver)
        assertEquals("false", android(receiver!!, "exported"))
    }

    @Test
    fun `the release merged manifest starts no WorkManager by itself`() {
        val startup = component("androidx.startup.InitializationProvider")

        assertNotNull("the other libraries' initializers stay", startup)
        assertEquals(
            emptyList<String>(),
            children(startup!!, "meta-data").mapNotNull {
                android(it, "name")
            }.filter { it.startsWith("androidx.work") }
        )
    }

    @Test
    fun `only the app's activities and components a system permission guards are open to other apps`() {
        val open = components().filter { android(it, "exported") == "true" }
            .associate { android(it, "name") to android(it, "permission") }

        assertEquals(
            mapOf(
                "com.stridelikeaboss.app.MainActivity" to null,
                CALLBACK_ACTIVITY to null,
                LINK_ACTIVITY to null,
                // Only Google Play services holds the permission to send a push.
                "com.google.firebase.iid.FirebaseInstanceIdReceiver" to "com.google.android.c2dm.permission.SEND",
                // Android's own shell and system alone hold DUMP.
                "androidx.profileinstaller.ProfileInstallReceiver" to "android.permission.DUMP",
                "androidx.work.impl.diagnostics.DiagnosticsReceiver" to "android.permission.DUMP",
                // Android's own scheduler and widget service alone hold these two.
                "androidx.work.impl.background.systemjob.SystemJobService" to "android.permission.BIND_JOB_SERVICE",
                "androidx.glance.appwidget.GlanceRemoteViewsService" to "android.permission.BIND_REMOTEVIEWS"
            ),
            open
        )
    }

    private fun components(): List<Element> = children(manifest, "application").single().childElements()

    private fun component(name: String): Element? = components().firstOrNull { android(it, "name") == name }

    private fun filters(): List<Element> = children(manifest, "application")
        .flatMap { application -> application.childElements() }
        .flatMap { component -> children(component, "intent-filter") }

    private fun children(parent: Element, name: String): List<Element> =
        parent.childElements().filter { it.tagName == name }

    private fun Element.childElements(): List<Element> =
        (0 until childNodes.length).map { childNodes.item(it) }.filterIsInstance<Element>()

    private fun android(element: Element, name: String): String? =
        element.getAttributeNS(ANDROID_NS, name).takeIf { element.hasAttributeNS(ANDROID_NS, name) }

    private companion object {
        const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
        const val VIEW = "android.intent.action.VIEW"
        const val CALLBACK_ACTIVITY = "com.stridelikeaboss.app.auth.OAuthCallbackActivity"
        const val LINK_ACTIVITY = "com.stridelikeaboss.app.route.LinkActivity"
        const val FIREBASE_INIT_PROVIDER = "com.google.firebase.provider.FirebaseInitProvider"
        const val MESSAGING_SERVICE = "com.stridelikeaboss.core.push.StrideMessagingService"
        const val DELETION_JOB = "com.stridelikeaboss.core.push.PushDeletionJob"
        const val WIDGET_RECEIVER = "com.stridelikeaboss.app.widget.DecisionsWidgetReceiver"
        const val OAUTH_SCHEME_ATTRIBUTE = """android:scheme="com.stridelikeaboss.app""""
        val DATA_ATTRIBUTES =
            listOf("scheme", "host", "port", "path", "pathPrefix", "pathPattern", "pathAdvancedPattern", "pathSuffix")
    }
}
