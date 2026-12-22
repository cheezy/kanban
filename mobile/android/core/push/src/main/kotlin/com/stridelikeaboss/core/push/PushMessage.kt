package com.stridelikeaboss.core.push

/**
 * A push as its data says it: strings alone, from the server's
 * `Kanban.Push.PayloadBuilder`. [title] and [body] are shown as they come,
 * and [count] is how many decisions wait, or null when the push does not say.
 */
internal data class PushMessage(
    val kind: NotificationKind?,
    val keys: RouteKeys,
    val title: String?,
    val body: String?,
    val count: Int?
) {
    /** A push with no text shows nothing; it only has the widget drawn again. */
    val silent: Boolean get() = title == null && body == null

    companion object {
        /** The kind of a push that names none, which the route table opens on Now. */
        const val NO_KIND = "now"

        /** Without a collapse id the push goes by [messageId], so it takes no other's place. */
        fun of(data: Map<String, String>, messageId: String?): PushMessage {
            val named = if (data[RouteKeys.KIND].isNullOrBlank()) data + (RouteKeys.KIND to NO_KIND) else data
            val keys = checkNotNull(RouteKeys.of(named::get)) { "a push with a kind has keys" }
            return PushMessage(
                kind = NotificationKind.ofPush(keys.kind),
                keys = keys.copy(collapseId = keys.collapseId ?: messageId),
                title = data["title"]?.takeIf(String::isNotBlank),
                body = data["body"]?.takeIf(String::isNotBlank),
                count = wholeNumber(data["count"])
            )
        }
    }
}

/** The number [text] writes in ASCII digits alone, or null: a sign, a fraction or a word is no number here. */
internal fun wholeNumber(text: String?): Int? =
    text?.takeIf { digits -> digits.all { char -> char in '0'..'9' } }?.toIntOrNull()
