package com.stridelikeaboss.app.boards

import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.signin.DebugSignInModule
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.TaskDetail
import com.stridelikeaboss.core.data.TaskLoad
import com.stridelikeaboss.core.data.TaskSource
import java.time.Clock
import java.util.Optional
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The task a debug build's stub launch opens, which the accessibility audit walks to. */
@RunWith(AndroidJUnit4::class)
class TaskModuleTest {
    @Test
    fun `a stub launch reads its task from the fixtures`() = runTest {
        val shown = mutableListOf<TaskDetail>()

        val loaded = task("allow").load(TASK) { task, _ -> shown.add(task) }

        assertEquals(TaskLoad.Loaded, loaded)
        assertEquals(listOf("Add the member table"), shown.map { task -> task.title })
    }

    @Test
    fun `a stub's task is online and keeps no copy`() = runTest {
        assertTrue(task("allow").online().first())
        assertNull(task("allow").cached(TASK))
    }

    @Test
    fun `a launch that names no stub reads the app's own client`() {
        val asked = assertThrows(IllegalStateException::class.java) { task(mode = null) }

        assertEquals(REAL, asked.message)
    }

    private fun task(mode: String?): TaskSource = TaskModule.task(
        stub = Optional.of(DebugSignInModule.stubTask()),
        launch = SavedStateHandle(mapOf(SignInViewModel.STUB_EXTRA to mode)),
        api = { error(REAL) },
        cache = { error(REAL) },
        connectivity = { error(REAL) },
        clock = Clock.systemUTC()
    )

    private companion object {
        const val TASK = 2701
        const val REAL = "the app's own"
    }
}
