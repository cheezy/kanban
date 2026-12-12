package com.stridelikeaboss.feature.review

import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.DiffLanguage
import com.stridelikeaboss.core.data.ReviewDiffLine
import com.stridelikeaboss.core.data.ReviewDiffSpan
import com.stridelikeaboss.core.data.ReviewFileDiff
import com.stridelikeaboss.core.data.ReviewFileNote
import com.stridelikeaboss.core.data.ReviewedFile
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Instant
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** A review's file on a device, where the accessibility checks give a real verdict as a person pages. */
@RunWith(AndroidJUnit4::class)
class DiffFileTest {
    @get:Rule
    val compose = createComposeRule()

    private val pressed = mutableListOf<String>()

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun pagesToTheNextFile() {
        showFile()

        compose.onNodeWithTag(DiffTags.NEXT).performClick()
        compose.waitForIdle()

        assertEquals(listOf("next"), pressed)
    }

    @Test
    fun pagesToThePreviousFile() {
        showFile()

        compose.onNodeWithTag(DiffTags.PREVIOUS).performClick()
        compose.waitForIdle()

        assertEquals(listOf("previous"), pressed)
    }

    @Test
    fun goesBackToTheVerdicts() {
        showFile()

        compose.onNodeWithTag(DiffTags.BACK).performClick()
        compose.waitForIdle()

        assertEquals(listOf("back"), pressed)
    }

    private fun showFile() {
        val actions = DiffActions(
            onBack = { pressed += "back" },
            onNext = { pressed += "next" },
            onPrevious = { pressed += "previous" },
            onShowPage = {}
        )
        compose.setContent {
            StrideTheme(darkTheme = false) {
                DiffScreen(state = STATE, actions = actions, timeZone = TimeZone.getTimeZone("UTC"))
            }
        }
        compose.waitForIdle()
    }

    private companion object {
        const val TASK_ID = 2701
        const val FILES_VERSION = "v1-2026-12-11T09:30:00Z"
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")

        val FILE = ReviewFileDiff(
            index = 1,
            path = "lib/kanban_web/live/org_live/admin.html.heex",
            language = DiffLanguage.HEEX,
            fileCount = 2,
            additions = 2,
            deletions = 1,
            truncated = false,
            flagged = true,
            lines = listOf(
                ReviewDiffLine("hunk", null, null, listOf(ReviewDiffSpan("@@ -10,3 +10,4 @@", "plain"))),
                ReviewDiffLine("ctx", 10, 10, listOf(ReviewDiffSpan("<section>", "tag"))),
                ReviewDiffLine("del", 11, null, listOf(ReviewDiffSpan("  <p>{@seats}", "tag"))),
                ReviewDiffLine("add", null, 11, listOf(ReviewDiffSpan("  <p class=\"seats\">", "tag"))),
                ReviewDiffLine("add", null, 12, listOf(ReviewDiffSpan("    {length(@members)}", "plain")))
            ),
            notes = listOf(
                ReviewFileNote(
                    line = 12,
                    anchored = true,
                    severity = "important",
                    category = "pattern",
                    description = "The seat count reads the members in the template."
                ),
                ReviewFileNote(
                    line = null,
                    anchored = false,
                    severity = "minor",
                    category = "testing",
                    description = "No test covers a full organization."
                )
            ),
            filesVersion = FILES_VERSION
        )

        val STATE = DiffUiState(
            taskId = TASK_ID,
            files = listOf(
                ReviewedFile(
                    index = 0,
                    path = "lib/kanban/organizations.ex",
                    additions = 24,
                    deletions = 0,
                    flagged = false
                ),
                ReviewedFile(index = 1, path = FILE.path, additions = 2, deletions = 1, flagged = true)
            ),
            filesVersion = FILES_VERSION,
            pages = mapOf(FILE.index to DiffPage(DiffContent(FILE), NOW))
        )
    }
}
