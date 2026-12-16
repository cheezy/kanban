package com.stridelikeaboss.feature.review

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.ApprovalPrompt
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The AndroidApprove board's prompt text, read from the app's resources. */
@RunWith(AndroidJUnit4::class)
class ApprovalPromptsTest {
    private val prompts = ApprovalPrompts(ApplicationProvider.getApplicationContext<Context>())

    @Test
    fun `the prompt names the task, its title and the tasks approving lets start`() {
        assertEquals(
            ApprovalPrompt(
                title = "Approve W2701",
                subtitle = "Add seat count to org admin page",
                description = "Moves it to Done and lets 2 waiting tasks start.",
                cancel = "Cancel"
            ),
            prompts.prompt(Reviews.seatCount)
        )
    }

    @Test
    fun `one waiting task reads in the singular`() {
        val prompt = prompts.prompt(Reviews.seatCount.copy(holdsUp = listOf("W2702")))

        assertEquals("Moves it to Done and lets 1 waiting task start.", prompt.description)
    }

    @Test
    fun `with nothing waiting the prompt says only that it moves to Done`() {
        val prompt = prompts.prompt(Reviews.seatCount.copy(holdsUp = emptyList()))

        assertEquals("Moves it to Done.", prompt.description)
    }

    @Test
    @Config(qualifiers = "de")
    fun `the prompt reads in the device's language`() {
        assertEquals("Abbrechen", prompts.prompt(Reviews.seatCount).cancel)
    }
}
