package com.stridelikeaboss.core.data

import java.io.File
import java.io.IOException

/**
 * The ids of the entries a 404 forgot whose row could not be removed yet,
 * kept in memory and, one a line, in [file], so the app's next launch still
 * reads them as missing. With nothing owed there is no file.
 */
internal class OwedRemovals(private val file: () -> File) {
    private val ids: MutableSet<String> by lazy { read() }
    private var saved = true

    operator fun contains(id: String): Boolean = id in ids

    /** Owes [id]'s removal, and says whether the file holds it for the next launch. */
    fun add(id: String): Boolean {
        if (ids.add(id) || !saved) write()
        return saved
    }

    fun settle(id: String) {
        if (ids.remove(id)) write()
    }

    fun clear() {
        ids.clear()
        write()
    }

    private fun read(): MutableSet<String> = try {
        file().readLines().toMutableSet()
    } catch (_: IOException) {
        mutableSetOf()
    }

    private fun write() {
        val list = file()
        saved = if (ids.isEmpty()) list.delete() || !list.exists() else replace(list)
    }

    /** Writes beside [list] and moves the new one over it, so a write that fails keeps the ids already there. */
    private fun replace(list: File): Boolean = try {
        list.parentFile?.mkdirs()
        val fresh = File(list.path + FRESH)
        fresh.writeText(ids.joinToString("\n"))
        fresh.renameTo(list)
    } catch (_: IOException) {
        false
    }

    internal companion object {
        internal const val FRESH: String = ".new"
    }
}
