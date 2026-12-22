package com.stridelikeaboss.core.push

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.firebase.FirebaseApp
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FirebaseSetupTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @After
    fun stop() {
        FirebaseApp.getApps(context).toList().forEach(FirebaseApp::delete)
    }

    @Test
    fun `a build with no project starts no Firebase`() {
        FirebaseSetup.start(context, null)

        assertEquals(0, FirebaseApp.getApps(context).size)
    }

    @Test
    fun `a build with a project starts Firebase on its values`() {
        FirebaseSetup.start(context, config())

        val options = FirebaseApp.getInstance().options
        assertEquals(
            listOf(PROJECT, APPLICATION, KEY, SENDER),
            listOf(options.projectId, options.applicationId, options.apiKey, options.gcmSenderId)
        )
    }

    @Test
    fun `starting twice keeps the one Firebase app`() {
        FirebaseSetup.start(context, config())
        val first = FirebaseApp.getInstance()

        FirebaseSetup.start(context, config(project = "example-other"))

        assertEquals(listOf(first), FirebaseApp.getApps(context))
        assertEquals(PROJECT, FirebaseApp.getInstance().options.projectId)
    }

    @Test
    fun `all four values make a project`() {
        assertNotNull(config())
    }

    @Test
    fun `a build with no project id has no project`() {
        assertNull(config(project = ""))
    }

    @Test
    fun `a build with no app id has no project`() {
        assertNull(config(application = ""))
    }

    @Test
    fun `a build with no key has no project`() {
        assertNull(config(key = ""))
    }

    @Test
    fun `a build with no sender id has no project`() {
        assertNull(config(sender = " "))
    }

    private fun config(
        project: String = PROJECT,
        application: String = APPLICATION,
        key: String = KEY,
        sender: String = SENDER
    ): FirebaseConfig? = FirebaseConfig.of(project, application, key, sender)

    private companion object {
        const val PROJECT = "example-project"
        const val APPLICATION = "1:1234567890:android:0123456789abcdef"
        const val KEY = "example-key"
        const val SENDER = "1234567890"
    }
}
