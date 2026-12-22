package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.stridelikeaboss.core.designsystem.component.currentLocale
import java.time.Instant

/**
 * A sentence the Agents model chose, as a string resource and its arguments,
 * which may be a value [agentsString] says in the reader's language, such as
 * a [RelativeTime], or another sentence; or, with no resource, a server value
 * such as an agent's name, shown as it came.
 */
@Immutable
internal data class AgentsText(
    val resource: Int?,
    val args: List<Any> = emptyList(),
    /** The count a plural resource is chosen by, or null for a plain string. */
    val quantity: Int? = null,
    /** The text itself, when [resource] is null. */
    val verbatim: String = ""
) {
    companion object {
        fun plural(resource: Int, count: Int, vararg args: Any): AgentsText =
            AgentsText(resource, args.toList(), quantity = count)
    }
}

/** How long before [now] something happened, said in the reader's language ("22 minutes ago"). */
@Immutable
internal data class RelativeTime(val at: Instant, val now: Instant)

/** [day] as the composition's language writes it. */
@Composable
internal fun agentsString(day: CalendarDay): String = TargetDays.format(day, currentLocale())

/** [time] as the composition's language writes it. */
@Composable
internal fun agentsString(time: ColumnTime): String = ColumnTimes.format(time, currentLocale())

/** [names] as the composition's language joins them. */
@Composable
internal fun agentsString(names: NameList): String = NameLists.format(names, currentLocale())

/** [text] in the composition's language, its own arguments read first. */
@Composable
internal fun agentsString(text: AgentsText): String {
    val resource = text.resource ?: return text.verbatim
    val locale = currentLocale()
    val args = text.args.map { arg ->
        when (arg) {
            is RelativeTime -> LastActive.time(arg, locale)
            is CalendarDay -> TargetDays.format(arg, locale)
            is TaskShare -> TaskShares.format(arg, locale)
            is ColumnTime -> ColumnTimes.format(arg, locale)
            is AgentsText -> agentsString(arg)
            else -> arg
        }
    }.toTypedArray()
    return when (val quantity = text.quantity) {
        null -> stringResource(resource, *args)
        else -> pluralStringResource(resource, quantity, *args)
    }
}
