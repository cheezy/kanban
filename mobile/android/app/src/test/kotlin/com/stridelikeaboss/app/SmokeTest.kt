package com.stridelikeaboss.app

import android.app.Application
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.CoreAuth
import com.stridelikeaboss.core.data.CoreData
import com.stridelikeaboss.core.designsystem.StrideFonts
import com.stridelikeaboss.core.network.CoreNetwork
import com.stridelikeaboss.core.push.CorePush
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SmokeTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    @Test
    fun `core modules link into the app module`() {
        assertEquals(
            listOf("core:network", "core:auth", "core:data", "core:push"),
            listOf(CoreNetwork.NAME, CoreAuth.NAME, CoreData.NAME, CorePush.NAME)
        )
        assertNotNull(StrideFonts.Geist)
        assertNotNull(StrideFonts.GeistMono)
    }

    @Test
    fun `the app starts with nothing stored and shows its name`() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        assertTrue("the Hilt application runs", app is StrideApplication)
        assertTrue("no files stored", app.filesDir.list().isNullOrEmpty())
        assertTrue("no databases", app.databaseList().isEmpty())
        assertTrue("no shared preferences", !File(app.dataDir, "shared_prefs").exists())

        ActivityScenario.launch(MainActivity::class.java).use {
            // The root is blank until the token store answers, then Sign in shows the name.
            compose.waitUntilExactlyOneExists(hasText(app.getString(R.string.app_name)), WAIT_MILLIS)
            compose.onNodeWithText(app.getString(R.string.app_name)).assertIsDisplayed()
        }
    }

    private companion object {
        const val WAIT_MILLIS = 5_000L
    }
}
