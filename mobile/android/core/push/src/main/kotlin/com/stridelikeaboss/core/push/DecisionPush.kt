package com.stridelikeaboss.core.push

/**
 * The decisions a push tells the person about: [push] is the push's kind and
 * [decision] the API's kind of the card on Now. The widget's rows and the
 * app's route table both read it, so a row opens what its push opens. An
 * empty Ready column sends no push.
 */
public enum class DecisionPush(public val push: String, public val decision: String) {
    REVIEW("review_requested", "review"),
    RELEASED("task_unclaimed", "released"),
    CLAIM_EXPIRED("claim_expired", "claim_expired"),
    HOOK_FAILED("after_goal_failed", "hook_failed");

    public companion object {
        /** The decision a push of kind [push] is about, or null for one this app does not know. */
        public fun ofPush(push: String): DecisionPush? = entries.find { entry -> entry.push == push }

        /** The push for the API's decision kind [decision], or null when it has none. */
        public fun ofDecision(decision: String): DecisionPush? = entries.find { entry -> entry.decision == decision }
    }
}
