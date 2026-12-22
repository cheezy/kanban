package com.stridelikeaboss.core.push

/**
 * Where a tap goes, as a push says it: the event's [kind] and the ids it is
 * about, which the server sends as strings. The widget's rows carry the same
 * keys, so the app's one route table reads both. It holds no title.
 * [route] and [decisionId] are the sender's text, to compare and never show;
 * [collapseId] names the notification the tap was on.
 */
public data class RouteKeys(
    val kind: String,
    val taskId: Int?,
    val boardId: Int?,
    val route: String? = null,
    val notificationId: Int? = null,
    val decisionId: String? = null,
    val targetId: Int? = null,
    val commentId: Int? = null,
    val collapseId: String? = null
) {
    /** The keys as a push carries them; one that is missing is left out. */
    public fun toMap(): Map<String, String> = buildMap {
        put(KIND, kind)
        route?.let { route -> put(ROUTE, route) }
        notificationId?.let { id -> put(NOTIFICATION_ID, id.toString()) }
        taskId?.let { id -> put(TASK_ID, id.toString()) }
        boardId?.let { id -> put(BOARD_ID, id.toString()) }
        decisionId?.let { id -> put(DECISION_ID, id) }
        targetId?.let { id -> put(TARGET_ID, id.toString()) }
        commentId?.let { id -> put(COMMENT_ID, id.toString()) }
        collapseId?.let { id -> put(COLLAPSE_ID, id) }
    }

    public companion object {
        internal const val KIND: String = "kind"
        internal const val ROUTE: String = "route"
        internal const val NOTIFICATION_ID: String = "notification_id"
        internal const val TASK_ID: String = "task_id"
        internal const val BOARD_ID: String = "board_id"
        internal const val DECISION_ID: String = "decision_id"
        internal const val TARGET_ID: String = "target_id"
        internal const val COMMENT_ID: String = "comment_id"
        internal const val COLLAPSE_ID: String = "collapse_id"

        /**
         * The keys [read] holds, an intent's extras or a message's data, or
         * null when it names no kind and so asks for no route. An id that is
         * not a positive number in ASCII digits is dropped, since another app
         * can send the app an intent.
         */
        public fun of(read: (String) -> String?): RouteKeys? {
            val kind = text(read(KIND)) ?: return null
            return RouteKeys(
                kind = kind,
                taskId = id(read(TASK_ID)),
                boardId = id(read(BOARD_ID)),
                route = text(read(ROUTE)),
                notificationId = id(read(NOTIFICATION_ID)),
                decisionId = text(read(DECISION_ID)),
                targetId = id(read(TARGET_ID)),
                commentId = id(read(COMMENT_ID)),
                collapseId = text(read(COLLAPSE_ID))
            )
        }

        private fun text(value: String?): String? = value?.takeIf(String::isNotBlank)

        private fun id(value: String?): Int? = wholeNumber(value)?.takeIf { id -> id > 0 }
    }
}
