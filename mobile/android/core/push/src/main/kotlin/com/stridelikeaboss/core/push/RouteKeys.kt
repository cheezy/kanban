package com.stridelikeaboss.core.push

/**
 * Where a tap goes, as a push says it: the event's [kind] and the ids it is
 * about, which the server sends as strings. The widget's rows carry the same
 * keys, so the app's one route table reads both. It holds no title.
 */
public data class RouteKeys(val kind: String, val taskId: Int?, val boardId: Int?) {
    /** The keys as a push carries them; an id that is missing is left out. */
    public fun toMap(): Map<String, String> = buildMap {
        put(KIND, kind)
        taskId?.let { id -> put(TASK_ID, id.toString()) }
        boardId?.let { id -> put(BOARD_ID, id.toString()) }
    }

    public companion object {
        internal const val KIND: String = "kind"
        internal const val TASK_ID: String = "task_id"
        internal const val BOARD_ID: String = "board_id"

        /**
         * The keys [read] holds, an intent's extras or a message's data, or
         * null when it names no kind and so asks for no route. An id that is
         * not a positive number in ASCII digits is dropped, since another app
         * can send the app an intent.
         */
        public fun of(read: (String) -> String?): RouteKeys? {
            val kind = read(KIND)?.takeIf(String::isNotBlank) ?: return null
            return RouteKeys(kind, id(read(TASK_ID)), id(read(BOARD_ID)))
        }

        private fun id(text: String?): Int? = text
            ?.takeIf { digits -> digits.all { char -> char in '0'..'9' } }
            ?.toIntOrNull()
            ?.takeIf { id -> id > 0 }
    }
}
