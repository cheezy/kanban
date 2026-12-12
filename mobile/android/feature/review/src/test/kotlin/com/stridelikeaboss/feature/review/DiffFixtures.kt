package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.CachedReviewFile
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DiffLanguage
import com.stridelikeaboss.core.data.ReviewDiffLine
import com.stridelikeaboss.core.data.ReviewDiffSpan
import com.stridelikeaboss.core.data.ReviewFileDiff
import com.stridelikeaboss.core.data.ReviewFileLoad
import com.stridelikeaboss.core.data.ReviewFileMove
import com.stridelikeaboss.core.data.ReviewFileNote
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewFileTarget
import com.stridelikeaboss.core.data.ShownReviewFile
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The files of [Reviews.seatCount] as the AndroidDiff board draws them: the flagged HEEx file first. */
internal object Diffs {
    const val NOTE = "The seat count reads the members in the template; count them in the context."
    const val FILE_NOTE = "No test covers a full organization."

    /** admin.html.heex, index 2: four lines, a note on line 12 and one on the whole file. */
    val heex: ReviewFileDiff = ReviewFileDiff(
        index = 2,
        path = "lib/kanban_web/live/org_live/admin.html.heex",
        language = DiffLanguage.HEEX,
        fileCount = 5,
        additions = 9,
        deletions = 3,
        truncated = false,
        flagged = true,
        lines = listOf(
            line("hunk", null, null, span("@@ -10,3 +10,4 @@", "plain")),
            line("ctx", 10, 10, span("<section>", "tag")),
            line("del", 11, null, span("  <p>", "tag"), span("{@seats}", "plain")),
            line("add", null, 11, span("  <p class=\"seats\">", "tag")),
            line("add", null, 12, span("    {length(@members)}", "plain"))
        ),
        notes = listOf(
            ReviewFileNote(
                line = 12,
                anchored = true,
                severity = "important",
                category = "pattern",
                description = NOTE
            ),
            ReviewFileNote(
                line = null,
                anchored = false,
                severity = "minor",
                category = "testing",
                description = FILE_NOTE
            )
        ),
        filesVersion = Reviews.FILES_VERSION
    )

    /** admin.ex, index 0, with no notes. */
    val admin: ReviewFileDiff = heex.copy(
        index = 0,
        path = "lib/kanban_web/live/org_live/admin.ex",
        language = DiffLanguage.ELIXIR,
        additions = 11,
        deletions = 2,
        flagged = false,
        lines = listOf(line("add", null, 1, span("defmodule", "keyword"), span(" Admin", "module"))),
        notes = emptyList()
    )

    /** A file of the review at [index] with the board's lines. */
    fun of(index: Int, path: String = "file-$index.ex"): ReviewFileDiff = admin.copy(index = index, path = path)

    fun line(kind: String, old: Int?, new: Int?, vararg spans: ReviewDiffSpan): ReviewDiffLine =
        ReviewDiffLine(kind, old, new, spans.toList())

    fun span(text: String, highlight: String): ReviewDiffSpan = ReviewDiffSpan(text, highlight)
}

/** A [ReviewFileSource] whose answers, cache and network a test drives, by the file asked for. */
internal class FakeReviewFileSource : ReviewFileSource {
    /** Each file asked for, in order. */
    val asked = mutableListOf<ReviewFileTarget>()

    /** What a load of a target answers; by default the file at its index, fetched at [NOW]. */
    var answer: suspend (ReviewFileTarget) -> Answer = { target -> Answer.Shown(Diffs.of(target.index, target.path)) }

    val saved = mutableMapOf<Int, CachedReviewFile>()
    val network = MutableStateFlow(true)

    override suspend fun load(
        target: ReviewFileTarget,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad {
        asked += target
        return when (val next = answer(target)) {
            is Answer.Shown -> {
                show(ShownReviewFile(next.diff, NOW, next.moved))
                ReviewFileLoad.Loaded
            }

            Answer.Gone -> ReviewFileLoad.Gone

            is Answer.Fail -> ReviewFileLoad.Failed(next.error, next.moved)
        }
    }

    override suspend fun cached(target: ReviewFileTarget): CachedReviewFile? =
        saved[target.index]?.takeIf { kept -> kept.diff.filesVersion == target.filesVersion }

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        val after = answer
        answer = { _ ->
            answer = after
            gate.await()
        }
        return gate
    }

    sealed interface Answer {
        data class Shown(val diff: ReviewFileDiff, val moved: ReviewFileMove? = null) : Answer

        data object Gone : Answer

        data class Fail(val error: DecisionError, val moved: ReviewFileMove? = null) : Answer
    }
}
