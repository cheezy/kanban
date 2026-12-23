package com.stridelikeaboss.app

import android.provider.Settings
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Opens every screen on a device and runs the Accessibility Test Framework's
 * checks over it, in English, in German at the largest text and display size,
 * and in Japanese with bold text. No text may be cut off, and a long German
 * word must break with a hyphen. `audit.sh` runs it (docs/android-accessibility.md).
 */
@LocalGate
@RunWith(Parameterized::class)
internal class AccessibilityAuditTest(private val walk: AuditWalk, private val settings: AuditSettings) {
    @get:Rule(order = 0)
    val device = DeviceSettings(settings)

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val audit by lazy { AppAudit(compose, settings) }

    @Before
    fun checksOnAStillScreen() {
        val resolver = InstrumentationRegistry.getInstrumentation().targetContext.contentResolver
        val scale = Settings.Global.getFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        assertEquals("animations are off, so no check measures a moving control", 0f, scale)
    }

    @After
    fun closeTheApp() {
        audit.close()
    }

    @Test
    fun everyScreenPassesTheAccessibilityTestFrameworkChecks() {
        walk.steps(audit)

        assertEquals("", audit.findings.joinToString("\n"))
        assertEquals(walk.screens(audit.hasRail), audit.audited)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}-{1}")
        fun walks(): List<Array<Any>> =
            AuditWalk.entries.flatMap { walk -> AuditSettings.entries.map { settings -> arrayOf(walk, settings) } }
    }
}
