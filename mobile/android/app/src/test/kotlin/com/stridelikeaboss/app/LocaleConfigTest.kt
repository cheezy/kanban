package com.stridelikeaboss.app

import android.content.Context
import android.content.res.Configuration
import android.content.res.XmlResourceParser
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

/**
 * The per-app language list, locales_config.xml, which `mix mobile.strings`
 * writes: Android 13 and later offer its locales in the app's language
 * setting. ReleaseManifestTest checks the release manifest names it, and
 * LanguageListTest that a device reads it.
 */
@RunWith(AndroidJUnit4::class)
class LocaleConfigTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `the language list offers the seven locales`() {
        assertEquals(LOCALES, localesIn(context.resources.getXml(R.xml.locales_config)))
    }

    @Test
    fun `every language the list offers has its own strings`() {
        val english = titleIn("en")

        assertEquals(emptyList<String>(), (LOCALES - "en").filter { titleIn(it) == english })
    }

    private fun localesIn(parser: XmlResourceParser): List<String?> {
        val locales = mutableListOf<String?>()
        parser.use {
            while (it.next() != XmlPullParser.END_DOCUMENT) {
                if (it.eventType == XmlPullParser.START_TAG && it.name == "locale") {
                    locales += it.getAttributeValue(ANDROID_NS, "name")
                }
            }
        }
        return locales
    }

    private fun titleIn(tag: String): String {
        val configuration = Configuration(context.resources.configuration)
        configuration.setLocale(Locale.forLanguageTag(tag))
        return context.createConfigurationContext(configuration).getString(DesignR.string.update_required_title)
    }

    private companion object {
        const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
        val LOCALES = listOf("de", "en", "es", "fr", "ja", "pt", "zh-Hans")
    }
}
