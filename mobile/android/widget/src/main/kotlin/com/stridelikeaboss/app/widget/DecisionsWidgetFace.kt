package com.stridelikeaboss.app.widget

import android.content.Context
import android.icu.text.MeasureFormat
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.designsystem.component.ElapsedTime
import com.stridelikeaboss.core.push.RouteKeys
import java.text.NumberFormat
import java.time.Duration
import java.util.Locale

/** The two layouts of the widget. */
internal enum class DecisionsWidgetLayout { SMALL, MEDIUM }

/** What one layout draws, in words: the composables only lay it out. */
internal data class DecisionsWidgetFace(
    val layout: DecisionsWidgetLayout,
    val heading: String,
    val count: String? = null,
    val note: String? = null,
    val rows: List<DecisionsWidgetRow> = emptyList(),
    val showsLogo: Boolean = true,
    val showsHeading: Boolean = true
)

/** One row of the medium layout, as "W2701 Review · holds up 3". */
internal data class DecisionsWidgetRow(
    val kind: DecisionKind,
    val identifier: String?,
    val text: String,
    val tap: RouteKeys
)

/** Says [DecisionsWidgetData] in the language of [context], for a layout with room for all of it. */
internal class DecisionsWidgetWords(private val context: Context) {
    private val locale: Locale get() = context.resources.configuration.locales[0]

    fun face(data: DecisionsWidgetData, layout: DecisionsWidgetLayout): DecisionsWidgetFace = when (data) {
        DecisionsWidgetData.SignedOut -> message(layout, DesignR.string.widget_signed_out)
        DecisionsWidgetData.NotLoaded -> message(layout, DesignR.string.widget_open_app)
        DecisionsWidgetData.Unavailable -> DecisionsWidgetFace(layout, title())
        is DecisionsWidgetData.Waiting -> waiting(data, layout)
    }

    private fun waiting(data: DecisionsWidgetData.Waiting, layout: DecisionsWidgetLayout): DecisionsWidgetFace {
        val stale = data.age?.let(::updated)
        val nothing = context.getString(DesignR.string.now_empty).takeIf { data.waiting == 0 }
        val count = NumberFormat.getIntegerInstance(locale).format(data.waiting)
        return when (layout) {
            DecisionsWidgetLayout.SMALL -> DecisionsWidgetFace(
                layout = layout,
                heading = context.getString(DesignR.string.widget_waiting_label),
                count = count,
                note = stale ?: nothing ?: counts(data)
            )

            // The line saying how old the list is takes the last row's place.
            DecisionsWidgetLayout.MEDIUM -> DecisionsWidgetFace(
                layout = layout,
                heading = title(),
                count = count,
                note = stale ?: nothing,
                rows = data.rows
                    .take(DecisionsWidgetData.ROW_LIMIT - listOfNotNull(stale).size)
                    .map(::row)
            )
        }
    }

    private fun title(): String = context.getString(DesignR.string.widget_waiting_title)

    private fun message(layout: DecisionsWidgetLayout, text: Int) =
        DecisionsWidgetFace(layout, title(), note = context.getString(text))

    /** "1 review · 3 problems", either alone when there are none of the other, or null for neither. */
    private fun counts(data: DecisionsWidgetData.Waiting): String? {
        val reviews = quantity(DesignR.plurals.widget_reviews, data.reviews)
        val problems = quantity(DesignR.plurals.widget_problems, data.problems)
        return if (reviews != null && problems != null) {
            context.getString(DesignR.string.widget_counts, reviews, problems)
        } else {
            reviews ?: problems
        }
    }

    private fun updated(age: Duration): String = context.getString(
        DesignR.string.widget_updated,
        ElapsedTime.text(age, locale, MeasureFormat.FormatWidth.NARROW)
    )

    private fun row(entry: DecisionsWidgetEntry): DecisionsWidgetRow {
        val kind = context.getString(entry.kind.label)
        val holdsUp = quantity(DesignR.plurals.decision_holds_up, entry.holdsUp)
        return DecisionsWidgetRow(
            kind = entry.kind,
            identifier = entry.identifier,
            text = holdsUp?.let { held -> context.getString(DesignR.string.widget_row, kind, held) } ?: kind,
            tap = entry.tap
        )
    }

    private fun quantity(plural: Int, count: Int): String? =
        count.takeIf { it > 0 }?.let { context.resources.getQuantityString(plural, it, it) }
}
