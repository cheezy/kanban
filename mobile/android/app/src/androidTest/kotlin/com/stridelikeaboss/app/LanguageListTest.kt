package com.stridelikeaboss.app

import android.app.LocaleConfig
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The installed app's per-app language list, as Android reads it from the
 * manifest's `localeConfig`: the locales its language setting offers. The list
 * arrived in Android 13 (API 33), and Android keeps it in no promised order.
 * Names stay without spaces, which D8 rejects below API 30.
 */
@RunWith(AndroidJUnit4::class)
@SdkSuppress(minSdkVersion = 33)
class LanguageListTest {
    @Test
    fun androidOffersTheSevenLocalesInTheAppLanguageSetting() {
        val config = LocaleConfig(ApplicationProvider.getApplicationContext<Context>())

        assertEquals(LocaleConfig.STATUS_SUCCESS, config.status)
        assertEquals(
            listOf("de", "en", "es", "fr", "ja", "pt", "zh-Hans"),
            config.supportedLocales?.toLanguageTags()?.split(",")?.sorted()
        )
    }
}
