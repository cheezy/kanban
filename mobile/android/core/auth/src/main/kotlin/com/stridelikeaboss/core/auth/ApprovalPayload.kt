package com.stridelikeaboss.core.auth

/**
 * The server's one-time challenge for an approval, as the app received it
 * (`POST /api/me/reviews/{task_id}/approval_challenge`). Every value is the
 * server's own, unchanged: `reviewRequestedAt` is signed as it was spelled.
 * It prints as redacted, since the nonce is a credential until it is used.
 */
public class ApprovalChallenge(
    public val nonce: String,
    public val taskId: Int,
    /** The task's `review_requested_at`, or an empty string when it has none. */
    public val reviewRequestedAt: String,
    public val decision: String,
    public val signingVersion: String
) {
    override fun toString(): String = "ApprovalChallenge(redacted)"
}

/**
 * The bytes an approval signs: five lines joined by a line feed, in UTF-8,
 * with no line feed at the end, as `Kanban.Reviews.ApprovalSignature` builds
 * them on the server and the iOS app's `ApprovalPayload` does.
 */
internal class ApprovalPayload private constructor(val nonce: String, val taskId: Int, val reviewRequestedAt: String) {
    val signingString: String
        get() = listOf(VERSION, nonce, taskId.toString(), reviewRequestedAt, DECISION).joinToString("\n")

    val bytes: ByteArray
        get() = signingString.encodeToByteArray()

    override fun toString(): String = "ApprovalPayload(redacted)"

    companion object {
        const val VERSION = "stride-approval-v1"
        const val DECISION = "approve"

        /**
         * The payload for [challenge], or null for a value that could change
         * the meaning of the lines, which is refused before anything is asked.
         */
        fun of(challenge: ApprovalChallenge): ApprovalPayload? = challenge.takeIf { it.isSignable() }?.let {
            ApprovalPayload(it.nonce, it.taskId, it.reviewRequestedAt)
        }

        private fun ApprovalChallenge.isSignable(): Boolean = signingVersion == VERSION &&
            decision == DECISION &&
            nonce.isNotEmpty() &&
            nonce.all(::isBase64UrlCharacter) &&
            taskId > 0 &&
            reviewRequestedAt.none(::isLineBreak)

        private fun isBase64UrlCharacter(c: Char): Boolean =
            c in 'A'..'Z' || c in 'a'..'z' || c in '0'..'9' || c == '-' || c == '_'

        /** The characters iOS's `CharacterSet.newlines` holds, so both apps refuse the same values. */
        private fun isLineBreak(c: Char): Boolean =
            c in '\u000A'..'\u000D' || c == '\u0085' || c == '\u2028' || c == '\u2029'
    }
}
