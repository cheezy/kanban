package com.stridelikeaboss.app

import android.content.Context
import android.content.res.XmlResourceParser
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.TokenStore
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.push.PushStore
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

/**
 * The token store's and the push store's folders and the cache's database must
 * stay out of every backup and device transfer:
 * Android 12 and later read data_extraction_rules.xml, Android 9 to 11 read
 * backup_rules.xml. ReleaseManifestTest checks the manifest names both.
 */
@RunWith(AndroidJUnit4::class)
class BackupRulesTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val tokenFolder = Exclude(domain = "file", path = "${TokenStore.FOLDER}/")
    private val pushFolder = Exclude(domain = "file", path = "${PushStore.FOLDER}/")

    // Android leaves out a database's -journal and -wal files with it; the -shm index is named too.
    private val cache = listOf(
        Exclude(domain = "database", path = Cache.DATABASE_NAME),
        Exclude(domain = "database", path = "${Cache.DATABASE_NAME}-shm")
    )
    private val excluded = listOf(tokenFolder, pushFolder) + cache

    @Test
    fun `the data extraction rules exclude each store and the cache from cloud backup and device transfer`() {
        val excludes = excludesBySection(context.resources.getXml(R.xml.data_extraction_rules))

        assertEquals(mapOf("cloud-backup" to excluded, "device-transfer" to excluded), excludes)
    }

    @Test
    fun `the backup rules exclude each store and the cache`() {
        val excludes = excludesBySection(context.resources.getXml(R.xml.backup_rules))

        assertEquals(mapOf("full-backup-content" to excluded), excludes)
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
