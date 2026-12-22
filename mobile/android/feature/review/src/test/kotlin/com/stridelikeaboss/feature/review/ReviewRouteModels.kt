package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.stridelikeaboss.core.data.Review
import dagger.Lazy

/** The view models behind the review's routes, as the app shares them, over fakes a test reads. */
internal class ReviewRouteModels(shown: Review = Workspaces.review) {
    val reviews = FakeReviewSource().apply { answer = { FakeReviewSource.Answer.Shown(shown, NOW) } }
    val approval = FakeApprovalSource()
    val signing = FakeApprovalSigning()
    val queue = ReviewQueueViewModel(Lazy { FakeReviewQueue() }, FIXED_CLOCK)
    val review = ReviewViewModel(
        Lazy { reviews },
        FIXED_CLOCK,
        ApproveFlow(Lazy { approval }, signing, CountingKeys()),
        ApprovalPrompts(ApplicationProvider.getApplicationContext())
    )
    val changes = RequestChangesViewModel(
        RequestChangesFlow(Lazy { FakeChangesSource() }, CountingKeys()),
        Lazy { reviews },
        SavedStateHandle()
    )
    val diff = DiffViewModel(Lazy { FakeReviewFileSource() }, Lazy { reviews })
    val workspace = ReviewWorkspaceViewModel()
}
