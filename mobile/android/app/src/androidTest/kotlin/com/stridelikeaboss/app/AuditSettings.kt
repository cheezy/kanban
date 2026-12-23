package com.stridelikeaboss.app

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.os.LocaleList
import android.os.ParcelFileDescriptor
import android.util.DisplayMetrics
import android.view.Display
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.rules.ExternalResource

/** How the person has set up the device the audit runs on. */
internal enum class AuditSettings(
    val language: String,
    val fontScale: Float = 1f,
    val isDark: Boolean = false,
    val isLargestDisplay: Boolean = false,
    val isBold: Boolean = false
) {
    ENGLISH_LIGHT("en-US"),
    GERMAN_LARGEST("de-DE", fontScale = 2f, isDark = true, isLargestDisplay = true),
    JAPANESE_BOLD("ja-JP", isBold = true);

    /** Whether [configuration] is the one these settings give the app. */
    fun match(configuration: Configuration): Boolean = configuration.locales[0].toLanguageTag() == language &&
        configuration.fontScale == fontScale &&
        configuration.isNightModeActive == isDark &&
        configuration.fontWeightAdjustment == if (isBold) BOLD else 0

    companion object {
        /** What Android's Bold text setting adds to a font's weight. */
        const val BOLD = 300
    }
}

/** Puts the device in [settings] for a test and back to the emulators' own settings after it. */
internal class DeviceSettings(private val settings: AuditSettings) : ExternalResource() {
    private val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val locales = context.getSystemService(LocaleManager::class.java)

    override fun before() {
        shell("settings put system font_scale ${settings.fontScale}")
        shell("settings put secure font_weight_adjustment ${if (settings.isBold) AuditSettings.BOLD else 0}")
        shell("cmd uimode night ${if (settings.isDark) "yes" else "no"}")
        if (settings.isLargestDisplay) shell("wm density ${largestDensity()}")
        locales.applicationLocales = LocaleList.forLanguageTags(settings.language)
        automation.waitForIdle(QUIET_MILLIS, WAIT_MILLIS)
    }

    override fun after() {
        locales.applicationLocales = LocaleList.getEmptyLocaleList()
        shell("settings put system font_scale 1.0")
        shell("settings delete secure font_weight_adjustment")
        shell("cmd uimode night no")
        shell("wm density reset")
        automation.waitForIdle(QUIET_MILLIS, WAIT_MILLIS)
    }

    /** Settings' largest display size: half as large again, while the window stays 320 dp wide. */
    private fun largestDensity(): Int {
        val physical = Regex("Physical density: (\\d+)").find(shell("wm density"))
        val density = requireNotNull(physical).groupValues[1].toInt()
        val mode = context.getSystemService(DisplayManager::class.java)
            .getDisplay(Display.DEFAULT_DISPLAY).mode
        val narrowest = minOf(mode.physicalWidth, mode.physicalHeight) * DisplayMetrics.DENSITY_DEFAULT / MIN_WIDTH
        return minOf(density * 3 / 2, narrowest)
    }

    /** Runs [command] as the shell user and returns what it printed, read to its end so that it has finished. */
    private fun shell(command: String): String {
        val output = automation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { reader -> reader.readText() }
    }

    private companion object {
        const val MIN_WIDTH = 320
        const val QUIET_MILLIS = 500L
        const val WAIT_MILLIS = 10_000L
    }
}
