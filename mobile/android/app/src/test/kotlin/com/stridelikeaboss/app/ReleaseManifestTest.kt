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
 * the token store out of a backup and a device transfer, and name the per-app
 * language list, whose locales LocaleConfigTest checks.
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
        val views = filters().filter { filter -> children(filter, "action").any { android(it, "name") == VIEW } }

        assertEquals("one VIEW filter", 1, views.size)
        val filter = views.single()
        assertEquals("true", android(filter, "autoVerify"))
        assertEquals(
            setOf("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"),
            children(filter, "category").mapNotNull { android(it, "name") }.toSet()
        )
        val data = children(filter, "data").map { element -> DATA_ATTRIBUTES.associateWith { android(element, it) } }
        assertEquals(
            listOf(mapOf("scheme" to "https", "host" to "www.stridelikeaboss.com", "path" to "/oauth/callback")),
            data.map { attributes -> attributes.filterValues { it != null } }
        )
        assertEquals(CALLBACK_ACTIVITY, android(filter.parentNode as Element, "name"))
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
    fun `the release merged manifest asks for the network and biometric permissions only`() {
        val asked = children(manifest, "uses-permission").mapNotNull { android(it, "name") }.toSet()

        assertEquals(
            setOf(
                "android.permission.INTERNET",
                "android.permission.ACCESS_NETWORK_STATE",
                "android.permission.USE_BIOMETRIC",
                "android.permission.USE_FINGERPRINT",
                // androidx.core's own, which lets the app's receivers hear only the app.
                "com.stridelikeaboss.app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
            ),
            asked
        )
    }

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
        const val OAUTH_SCHEME_ATTRIBUTE = """android:scheme="com.stridelikeaboss.app""""
        val DATA_ATTRIBUTES =
            listOf("scheme", "host", "port", "path", "pathPrefix", "pathPattern", "pathAdvancedPattern", "pathSuffix")
    }
}
