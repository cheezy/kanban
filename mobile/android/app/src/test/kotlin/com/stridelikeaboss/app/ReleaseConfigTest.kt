package com.stridelikeaboss.app

import com.stridelikeaboss.core.auth.TokenStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import org.w3c.dom.Element

/**
 * The settings of the release build that Google Play and the person's own
 * device act on (W2865, docs/android-release.md), read from what the release
 * build merges, since the debug build replaces some of them.
 */
class ReleaseConfigTest {
    private val application = ReleaseManifest.application

    @Test
    fun `the release manifest is not debuggable and allows no cleartext traffic`() {
        assertNotEquals("true", android(application, "debuggable"))
        assertNotEquals("true", android(application, "usesCleartextTraffic"))
        assertEquals("@xml/network_security_config", android(application, "networkSecurityConfig"))

        val config = ReleaseManifest.resource("xml/network_security_config.xml")
        val rules = config.childElements().map { it.tagName to it.getAttribute("cleartextTrafficPermitted") }
        assertEquals(listOf("base-config" to "false"), rules)
    }

    @Test
    fun `the token store is excluded from backup and device transfer`() {
        assertEquals("false", android(application, "allowBackup"))
        assertEquals("@xml/data_extraction_rules", android(application, "dataExtractionRules"))
        assertEquals("@xml/backup_rules", android(application, "fullBackupContent"))

        val rules = ReleaseManifest.resource("xml/data_extraction_rules.xml")
        val sections = rules.childElements() + ReleaseManifest.resource("xml/backup_rules.xml")
        assertEquals(listOf("cloud-backup", "device-transfer", "full-backup-content"), sections.map { it.tagName })
        assertEquals(emptyList<String>(), sections.filterNot(::excludesTokenStore).map { it.tagName })
    }

    @Test
    fun `the release manifest names an adaptive icon with a monochrome layer`() {
        assertEquals("@mipmap/ic_launcher", android(application, "icon"))
        assertEquals("@mipmap/ic_launcher", android(application, "roundIcon"))

        val icon = ReleaseManifest.resource("mipmap-anydpi/ic_launcher.xml")
        assertEquals("adaptive-icon", icon.tagName)
        assertEquals(
            listOf(
                "background" to "@android:color/white",
                "foreground" to "@drawable/ic_launcher_foreground",
                "monochrome" to "@drawable/ic_launcher_monochrome"
            ),
            icon.childElements().map { it.tagName to android(it, "drawable") }
        )
    }

    private fun excludesTokenStore(section: Element): Boolean = children(section, "exclude").any {
        it.getAttribute("domain") == "file" && it.getAttribute("path") == "${TokenStore.FOLDER}/"
    }
}
