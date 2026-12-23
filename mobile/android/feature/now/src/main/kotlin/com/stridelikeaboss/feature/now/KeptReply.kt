package com.stridelikeaboss.feature.now

import android.os.Bundle

/**
 * An open reply, kept through the app's process ending as its task's id and
 * the draft alone: what the sheet says of the task comes from its card again.
 */
internal data class KeptReply(val taskId: Int, val draft: String) {
    fun bundle(): Bundle = Bundle().apply {
        putInt(TASK, taskId)
        putString(DRAFT, draft)
    }

    /** The sheet with the draft in it, from the card of the reply's task among [cards], or null when none offers it. */
    fun sheet(cards: List<NowCard>): NowSheet.Reply? = cards
        .firstOrNull { card -> card.taskId == taskId && NowAction.REPLY in card.buttons }
        ?.reply()
        ?.copy(draft = draft)

    companion object {
        /** The saved state's one key for it. */
        const val KEY = "now_reply"
        private const val TASK = "task"
        private const val DRAFT = "draft"

        fun of(sheet: NowSheet?): KeptReply? =
            (sheet as? NowSheet.Reply)?.let { reply -> KeptReply(reply.taskId, reply.draft) }

        /** The reply [bundle] keeps, or null when no sheet was open. */
        fun read(bundle: Bundle?): KeptReply? {
            val draft = bundle?.getString(DRAFT) ?: return null
            return KeptReply(bundle.getInt(TASK), draft)
        }
    }
}

/** The Reply sheet for this card's task, still empty. */
internal fun NowCard.reply(): NowSheet.Reply? =
    taskId?.let { id -> NowSheet.Reply(id, content.identifier, content.title) }
