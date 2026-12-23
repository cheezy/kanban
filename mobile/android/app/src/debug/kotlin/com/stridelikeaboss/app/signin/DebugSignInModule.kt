package com.stridelikeaboss.app.signin

import android.content.Context
import com.stridelikeaboss.app.StubShellSource
import com.stridelikeaboss.app.agents.StubAgentSource
import com.stridelikeaboss.app.agents.StubGoalDetailSource
import com.stridelikeaboss.app.agents.StubGoalListSource
import com.stridelikeaboss.app.agents.StubTargetDetailSource
import com.stridelikeaboss.app.agents.StubTargetSource
import com.stridelikeaboss.app.boards.StubBoardSource
import com.stridelikeaboss.app.boards.StubTaskSource
import com.stridelikeaboss.app.capture.StubCaptureSource
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.app.now.StubDecisionSource
import com.stridelikeaboss.app.now.StubTaskActionSource
import com.stridelikeaboss.app.push.StubNotifySource
import com.stridelikeaboss.app.review.StubApproval
import com.stridelikeaboss.app.review.StubApprovalSigning
import com.stridelikeaboss.app.review.StubApprovalSource
import com.stridelikeaboss.app.review.StubChangesSource
import com.stridelikeaboss.app.review.StubReviewFileSource
import com.stridelikeaboss.app.review.StubReviewQueueSource
import com.stridelikeaboss.app.review.StubReviewSource
import com.stridelikeaboss.app.route.StubPageCheckSource
import com.stridelikeaboss.app.settings.StubSettingsSource
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.ServerConfig
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.CoroutineDispatcher

/**
 * Binds a debug build's stubs, answered from the same fixtures; a release
 * build has no such source set, so it binds none.
 */
@Module
@InstallIn(SingletonComponent::class)
internal object DebugSignInModule {
    /** A phone or a tablet, as the app tells the server at sign-in. */
    @Provides
    fun deviceClass(@ApplicationContext context: Context): DeviceClass =
        ThisDevice.deviceClass(context.resources.configuration.smallestScreenWidthDp)

    @Provides
    fun stubSignIn(server: ServerConfig, device: DeviceClass): StubSignInSource =
        StubSignInSource { mode -> StubSignIn.named(mode)?.services(server, device) }

    @Provides
    fun stubShell(): StubShellSource = StubShellSource { mode -> StubSignIn.named(mode)?.summary() }

    @Provides
    fun stubDecisions(server: ServerConfig): StubDecisionSource =
        StubDecisionSource { mode -> StubSignIn.named(mode)?.decisions(server) }

    @Provides
    fun stubReviewQueue(server: ServerConfig, device: DeviceClass): StubReviewQueueSource =
        StubReviewQueueSource { mode -> StubSignIn.named(mode)?.reviewQueue(server, device) }

    @Provides
    fun stubReview(device: DeviceClass): StubReviewSource =
        StubReviewSource { mode -> StubSignIn.named(mode)?.review(device) }

    @Provides
    fun stubReviewFile(): StubReviewFileSource = StubReviewFileSource { mode -> StubSignIn.named(mode)?.reviewFile() }

    @Provides
    fun stubApproval(): StubApprovalSource = StubApprovalSource { mode -> StubSignIn.named(mode)?.let { StubApproval } }

    @Provides
    fun stubChanges(): StubChangesSource = StubChangesSource { mode -> StubSignIn.named(mode)?.let { StubApproval } }

    @Provides
    fun stubApprovalSigning(): StubApprovalSigning = StubApprovalSigning { mode -> StubSignIn.named(mode)?.signing() }

    @Provides
    fun stubBoards(): StubBoardSource = StubBoardSource { mode -> StubSignIn.named(mode)?.boards() }

    @Provides
    fun stubTask(): StubTaskSource = StubTaskSource { mode -> StubSignIn.named(mode)?.task() }

    @Provides
    fun stubAgents(): StubAgentSource = StubAgentSource { mode -> StubSignIn.named(mode)?.agents() }

    @Provides
    fun stubTargets(): StubTargetSource = StubTargetSource { mode -> StubSignIn.named(mode)?.targets() }

    @Provides
    fun stubTarget(): StubTargetDetailSource = StubTargetDetailSource { mode -> StubSignIn.named(mode)?.target() }

    @Provides
    fun stubGoals(): StubGoalListSource = StubGoalListSource { mode -> StubSignIn.named(mode)?.goals() }

    @Provides
    fun stubGoal(): StubGoalDetailSource = StubGoalDetailSource { mode -> StubSignIn.named(mode)?.goal() }

    @Provides
    fun stubPages(): StubPageCheckSource = StubPageCheckSource { mode -> StubSignIn.named(mode)?.pages() }

    @Provides
    fun stubCapture(): StubCaptureSource = StubCaptureSource { mode -> StubSignIn.named(mode)?.capture() }

    @Provides
    fun stubNotify(): StubNotifySource = StubNotifySource { mode, answer -> StubSignIn.named(mode)?.notify(answer) }

    @Provides
    fun stubSettings(@IoDispatcher io: CoroutineDispatcher): StubSettingsSource =
        StubSettingsSource { mode -> StubSignIn.named(mode)?.settings(io) }

    @Provides
    fun stubTaskActions(): StubTaskActionSource = StubTaskActionSource { mode -> StubSignIn.named(mode)?.taskActions() }
}
