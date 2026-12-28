package com.stridelikeaboss.app

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.w3c.dom.Element

/**
 * What a release build carries, for the JVM tests that check it: the merged
 * manifest and the main source set's resources, which the app convention
 * plugin names in two system properties. Robolectric's own resources are the
 * debug build's.
 */
internal object ReleaseManifest {
    val text: String by lazy { File(property("stride.releaseManifest")).readText() }

    val root: Element by lazy { parse(text) }

    val application: Element get() = children(root, "application").single()

    /** A file of the main source set's `res`, such as `xml/backup_rules.xml`. */
    fun resource(path: String): Element = parse(File(property("stride.mainResources"), path).readText())

    private fun property(name: String): String =
        requireNotNull(System.getProperty(name)) { "the app convention plugin passes $name" }

    private fun parse(xml: String): Element {
        val factory = DocumentBuilderFactory.newInstance()
        factory.isNamespaceAware = true
        factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
        return factory.newDocumentBuilder().parse(xml.byteInputStream()).documentElement
    }
}

internal fun children(parent: Element, name: String): List<Element> =
    parent.childElements().filter { it.tagName == name }

internal fun Element.childElements(): List<Element> =
    (0 until childNodes.length).map { childNodes.item(it) }.filterIsInstance<Element>()

internal fun android(element: Element, name: String): String? =
    element.getAttributeNS(ANDROID_NS, name).takeIf { element.hasAttributeNS(ANDROID_NS, name) }

private const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
