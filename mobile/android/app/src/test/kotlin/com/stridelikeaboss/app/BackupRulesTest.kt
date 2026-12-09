package com.stridelikeaboss.app

import android.content.Context
import android.content.res.XmlResourceParser
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.TokenStore
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

/**
 * The token store's folder must stay out of every backup and device transfer:
 * Android 12 and later read data_extraction_rules.xml, Android 9 to 11 read
 * backup_rules.xml. ReleaseManifestTest checks the manifest names both.
 */
@RunWith(AndroidJUnit4::class)
class BackupRulesTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val tokenFolder = Exclude(domain = "file", path = "${TokenStore.FOLDER}/")

    @Test
    fun `the data extraction rules exclude the token store from cloud backup and device transfer`() {
        val excludes = excludesBySection(context.resources.getXml(R.xml.data_extraction_rules))

        assertEquals(
            mapOf("cloud-backup" to listOf(tokenFolder), "device-transfer" to listOf(tokenFolder)),
            excludes
        )
    }

    @Test
    fun `the backup rules exclude the token store`() {
        val excludes = excludesBySection(context.resources.getXml(R.xml.backup_rules))

        assertEquals(mapOf("full-backup-content" to listOf(tokenFolder)), excludes)
    }

    private data class Exclude(val domain: String?, val path: String?)

    private fun excludesBySection(parser: XmlResourceParser): Map<String, List<Exclude>> {
        val sections = mutableMapOf<String, MutableList<Exclude>>()
        val open = ArrayDeque<String>()
        parser.use {
            while (it.next() != XmlPullParser.END_DOCUMENT) {
                when (it.eventType) {
                    XmlPullParser.START_TAG -> {
                        if (it.name == "exclude") {
                            sections.getOrPut(open.last()) { mutableListOf() } +=
                                Exclude(it.getAttributeValue(null, "domain"), it.getAttributeValue(null, "path"))
                        }
                        open.addLast(it.name)
                    }

                    XmlPullParser.END_TAG -> open.removeLast()
                }
            }
        }
        return sections
    }
}
