package com.stridelikeaboss.core.designsystem.component

import android.content.res.Resources
import android.icu.text.ListFormatter
import android.os.Build
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors
import java.util.Locale

/**
 * A goal's task counts, as a [StrideProgressBar] draws them. A negative count
 * is none, and done, review, doing and blocked, in that order, never add up
 * to more than the total, so a stale or inconsistent answer still draws.
 */
@Immutable
public class ProgressCounts(total: Int, done: Int = 0, review: Int = 0, doing: Int = 0, blocked: Int = 0) {
    public val total: Int = total.coerceAtLeast(0)
    public val done: Int = done.coerceIn(0, this.total)
    public val review: Int = review.coerceIn(0, this.total - this.done)
    public val doing: Int = doing.coerceIn(0, this.total - this.done - this.review)
    public val blocked: Int = blocked.coerceIn(0, this.total - this.done - this.review - this.doing)

    internal val toDo: Int
        get() = total - done - review - doing - blocked

    internal val segments: List<ProgressSegment>
        get() =
            listOf(
                ProgressSegment(ProgressSegment.Kind.Done, done),
                ProgressSegment(ProgressSegment.Kind.Review, review),
                ProgressSegment(ProgressSegment.Kind.Doing, doing),
                ProgressSegment(ProgressSegment.Kind.Blocked, blocked),
                ProgressSegment(ProgressSegment.Kind.ToDo, toDo)
            ).filter { segment -> segment.count > 0 }

    /** The pieces a [StrideProgressBar] draws: the [segments], or one to-do piece the full width when there are no tasks. */
    internal val pieces: List<ProgressSegment>
        get() = segments.ifEmpty { listOf(ProgressSegment(ProgressSegment.Kind.ToDo, 1)) }

    /** The share of tasks done, from 0 to 1, which is 0 with no tasks. */
    internal val doneFraction: Float
        get() = if (total == 0) 0f else done.toFloat() / total

    /**
     * What TalkBack reads: "4 of 9 done, 1 in review, 2 in progress". Done
     * always reads, "0 of 9 done" too; a review, in-progress or blocked part
     * with no tasks is left out. The parts are joined as the locale's narrow list joins
     * them; before Android 13 the standard list adds "and" before the last.
     */
    internal fun reading(resources: Resources, locale: Locale): String {
        if (total == 0) return resources.getString(R.string.progress_no_tasks)
        val parts =
            listOfNotNull(
                resources.getQuantityString(R.plurals.progress_done, total, done, total),
                review.takeIf { it > 0 }?.let { resources.getQuantityString(R.plurals.progress_in_review, it, it) },
                doing.takeIf { it > 0 }?.let { resources.getQuantityString(R.plurals.progress_in_progress, it, it) },
                blocked.takeIf { it > 0 }?.let { resources.getQuantityString(R.plurals.progress_blocked, it, it) }
            )
        return narrowAndList(parts, locale)
    }

    override fun equals(other: Any?): Boolean = other is ProgressCounts &&
        total == other.total &&
        done == other.done &&
        review == other.review &&
        doing == other.doing &&
        blocked == other.blocked

    override fun hashCode(): Int = listOf(total, done, review, doing, blocked).hashCode()

    override fun toString(): String =
        "ProgressCounts(total=$total, done=$done, review=$review, doing=$doing, blocked=$blocked)"
}

/**
 * [parts] as the locale's narrow "and" list, as the iOS app reads it. The
 * narrow list came in Android 13; before it the locale's standard list is the
 * nearest.
 */
public fun narrowAndList(parts: List<String>, locale: Locale): String {
    val formatter = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        ListFormatter.getInstance(locale, ListFormatter.Type.AND, ListFormatter.Width.NARROW)
    } else {
        ListFormatter.getInstance(locale)
    }
    return formatter.format(parts)
}

/** One piece of a [StrideProgressBar]: a kind of task and how many there are. */
@Immutable
internal data class ProgressSegment(val kind: Kind, val count: Int) {
    internal enum class Kind {
        Done,
        Review,
        Doing,
        Blocked,
        ToDo;

        /** Whether the piece has a line round it, as the design draws the to-do piece. */
        internal val outlined: Boolean
            get() = this == ToDo

        internal fun fill(colors: StrideColors): Color = when (this) {
            Done -> colors.stDone
            Review -> colors.stReview
            Doing -> colors.stDoing
            Blocked -> colors.stBlocked
            ToDo -> colors.surfaceSunken
        }
    }

    companion object {
        /**
         * Each segment's width in a bar [width] wide with [gap] between
         * pieces: in proportion to its count, but never narrower than the gap,
         * so one task beside many still shows. The widths and gaps fill the
         * bar exactly.
         */
        internal fun widths(segments: List<ProgressSegment>, width: Float, gap: Float): List<Float> {
            if (segments.none { it.count > 0 }) return emptyList()
            val room = (width - gap * (segments.size - 1)).coerceAtLeast(0f)
            val floored = mutableSetOf<Int>()
            while (true) {
                val shared = segments.indices.filter { it !in floored }
                val count = shared.sumOf { segments[it].count }.toFloat()
                val left = (room - gap * floored.size).coerceAtLeast(0f)
                val share = shared.associateWith { left * segments[it].count / count }
                val small = shared.filter { share.getValue(it) < gap }
                if (small.isEmpty() || small.size == shared.size) {
                    return segments.indices.map { index ->
                        if (index in floored || index in small) gap else share.getValue(index)
                    }
                }
                floored += small
            }
        }
    }
}
