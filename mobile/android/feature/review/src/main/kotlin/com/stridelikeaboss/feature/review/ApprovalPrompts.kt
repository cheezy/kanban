package com.stridelikeaboss.feature.review

import android.content.Context
import com.stridelikeaboss.core.auth.ApprovalPrompt
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.designsystem.R as DesignR
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject

/**
 * The AndroidApprove board's prompt: "Approve W2701", the task's title as it
 * came, and what approving moves, read from the app's resources since the
 * view model holds no screen.
 */
internal class ApprovalPrompts @Inject constructor(@param:ApplicationContext private val context: Context) {
    fun prompt(review: Review): ApprovalPrompt {
        val resources = context.resources
        val waiting = review.holdsUp.size
        val description = if (waiting > 0) {
            resources.getQuantityString(DesignR.plurals.review_approve_prompt_description, waiting, waiting)
        } else {
            resources.getString(DesignR.string.review_approve_prompt_done)
        }
        return ApprovalPrompt(
            title = resources.getString(DesignR.string.review_approve_reason, review.identifier),
            subtitle = review.title,
            description = description,
            cancel = resources.getString(DesignR.string.review_approve_cancel)
        )
    }
}
