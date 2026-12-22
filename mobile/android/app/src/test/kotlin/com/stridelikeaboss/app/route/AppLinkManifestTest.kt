package com.stridelikeaboss.app.route

import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.PatternMatcher
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.w3c.dom.Element

/**
 * Which web pages the release build asks Android for, matched by Android's own
 * [IntentFilter], built from the merged release manifest the app convention
 * plugin names in the `stride.releaseManifest` property.
 */
@RunWith(AndroidJUnit4::class)
class AppLinkManifestTest {
    private val filter = linkFilter()

    @Test
    fun `the pages the app shows reach it`() {
        assertEquals(emptyList<String>(), SHOWN.filterNot { path -> matches(filter(), "$SITE$path") })
    }

    @Test
    fun `the intent filters skip boards new and board settings`() {
        val paths = listOf("/boards/new", "/boards/7/settings", "/boards/7/edit", "/boards/7/archive")

        assertEquals(emptyList<String>(), paths.filter { path -> matches(filter(), "$SITE$path") })
    }

    @Test
    fun `every other page of the site stays with the browser`() {
        val paths = listOf(
            "",
            "/",
            "/reviews",
            "/review/",
            "/agents/7",
            "/boards",
            "/boards/",
            "/boards/0",
            "/boards/7/",
            "/boards/7a",
            "/boards/7/goals/new",
            "/boards/7/goals/9/edit",
            "/boards/7/tasks/9",
            "/targets",
            "/targets/new",
            "/targets/archived",
            "/targets/7/edit",
            "/oauth/callback",
            "/users/settings"
        )

        assertEquals(emptyList<String>(), paths.filter { path -> matches(filter(), "$SITE$path") })
    }

    @Test
    fun `another site or scheme never reaches the app`() {
        val links = listOf(
            "https://stridelikeaboss.com/review",
            "https://www.stridelikeaboss.com.evil.example/review",
            "http://www.stridelikeaboss.com/review",
            "stride://www.stridelikeaboss.com/review"
        )

        assertEquals(emptyList<String>(), links.filter { link -> matches(filter(), link) })
    }

    @Test
    fun `Android 11 and earlier, which skip the advanced patterns, still leave the other pages out`() {
        val old = filter(skip = "pathAdvancedPattern")

        assertEquals(
            listOf("/review", "/agents", "/boards/12/tasks/2701/edit"),
            SHOWN.filter { path -> matches(old, "$SITE$path") }
        )
        assertEquals(false, matches(old, "$SITE/boards/new"))
        assertEquals(false, matches(old, "$SITE/boards/7/settings"))
    }

    @Test
    fun `the filter is verified, on the one site the route table reads`() {
        assertEquals("true", android(filter, "autoVerify"))
        assertEquals(listOf("https://${data("host").single()}"), listOf(RouteTable.SITE.origin))
        assertEquals(listOf("https"), data("scheme"))
    }

    private fun matches(filter: IntentFilter, link: String): Boolean {
        val uri = Uri.parse(link)
        val categories = setOf(Intent.CATEGORY_DEFAULT, Intent.CATEGORY_BROWSABLE)
        return filter.match(Intent.ACTION_VIEW, null, uri.scheme, uri, categories, "AppLinkManifestTest") >= 0
    }

    /** The manifest's filter as Android builds it, without the paths [skip] names. */
    private fun filter(skip: String? = null) = IntentFilter().apply {
        names("action").forEach(::addAction)
        names("category").forEach(::addCategory)
        data("scheme").forEach(::addDataScheme)
        for (host in data("host")) addDataAuthority(host, null)
        for ((attribute, kind) in PATHS - setOfNotNull(skip)) {
            for (path in data(attribute)) addDataPath(path, kind)
        }
    }

    private fun names(tag: String): List<String> = children(filter, tag).mapNotNull { element ->
        android(element, "name")
    }

    private fun data(attribute: String): List<String> =
        children(filter, "data").mapNotNull { element -> android(element, attribute) }

    private fun linkFilter(): Element {
        val factory = DocumentBuilderFactory.newInstance()
        factory.isNamespaceAware = true
        factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
        val manifest = File(requireNotNull(System.getProperty("stride.releaseManifest")))
        val activities = factory.newDocumentBuilder().parse(manifest).getElementsByTagName("activity")
        val activity = (0 until activities.length).map { index -> activities.item(index) as Element }
            .single { element -> android(element, "name") == LinkActivity::class.java.name }
        return children(activity, "intent-filter").single()
    }

    private fun children(parent: Element, tag: String): List<Element> =
        (0 until parent.childNodes.length).map { index -> parent.childNodes.item(index) }
            .filterIsInstance<Element>()
            .filter { element -> element.tagName == tag }

    private fun android(element: Element, name: String): String? =
        element.getAttributeNS(ANDROID_NS, name).takeIf { element.hasAttributeNS(ANDROID_NS, name) }

    private companion object {
        const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
        const val SITE = "https://www.stridelikeaboss.com"
        val PATHS = mapOf(
            "path" to PatternMatcher.PATTERN_LITERAL,
            "pathPrefix" to PatternMatcher.PATTERN_PREFIX,
            "pathPattern" to PatternMatcher.PATTERN_SIMPLE_GLOB,
            "pathAdvancedPattern" to PatternMatcher.PATTERN_ADVANCED_GLOB
        )
        val SHOWN = listOf(
            "/review",
            "/agents",
            "/boards/12",
            "/boards/12/goals/2684",
            "/boards/12/tasks/2701/edit",
            "/targets/31"
        )
    }
}
