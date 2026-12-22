package com.stridelikeaboss.feature.agents

import android.icu.text.ListFormatter
import androidx.compose.runtime.Immutable
import java.util.Locale

/** Agents' names, joined as the reader's language joins a list: "Claude, Codex, and Cursor". */
@Immutable
internal data class NameList(val names: List<String>)

internal object NameLists {
    fun format(list: NameList, locale: Locale): String = ListFormatter.getInstance(locale).format(list.names)
}
