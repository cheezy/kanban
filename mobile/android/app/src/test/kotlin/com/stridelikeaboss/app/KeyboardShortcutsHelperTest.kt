package com.stridelikeaboss.app

import android.app.Application
import android.content.res.Configuration
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** What the app adds to the system's keyboard shortcuts helper, which Meta+/ opens. */
@RunWith(AndroidJUnit4::class)
class KeyboardShortcutsHelperTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    @Test
    fun `the helper lists all five shortcuts, one key each with no modifier`() {
        val listed = helper().items.map { item -> Triple(item.label.toString(), item.keycode, item.modifiers) }

        assertEquals(
            listOf(
                Triple("Next review", KeyEvent.KEYCODE_J, 0),
                Triple("Previous review", KeyEvent.KEYCODE_K, 0),
                Triple("Next file", KeyEvent.KEYCODE_F, 0),
                Triple("Approve", KeyEvent.KEYCODE_A, 0),
                Triple("Request changes", KeyEvent.KEYCODE_R, 0)
            ),
            listed
        )
    }

    @Test
    fun `the helper names them under Review`() {
        assertEquals("Review", helper().label.toString())
    }

    @Test
    fun `the helper's names are in the app's language`() {
        val german = Configuration(app.resources.configuration).apply { setLocale(Locale.GERMAN) }

        val group = reviewShortcutGroup(app.createConfigurationContext(german).resources)

        assertEquals("Änderungen anfordern", group.items.last().label.toString())
    }

    /** The one group the running activity gives the system. */
    private fun helper(): KeyboardShortcutGroup {
        val groups = mutableListOf<KeyboardShortcutGroup>()
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity -> activity.onProvideKeyboardShortcuts(groups, null, KEYBOARD) }
        }
        return groups.single()
    }

    private companion object {
        const val KEYBOARD = 1
    }
}
