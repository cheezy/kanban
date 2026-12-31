package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.models.ApprovalChallengeRequest
import com.stridelikeaboss.core.network.generated.models.ApprovalChallengeResponse
import com.stridelikeaboss.core.network.generated.models.ApproveReviewRequest
import com.stridelikeaboss.core.network.generated.models.ApprovedReviewResponse
import com.stridelikeaboss.core.network.generated.models.ChangesRequestedReviewResponse
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.DeviceAttestationChallengeResponse
import com.stridelikeaboss.core.network.generated.models.DeviceAttestationRequest
import com.stridelikeaboss.core.network.generated.models.MeAfterGoalResponse
import com.stridelikeaboss.core.network.generated.models.MeAgentsResponse
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest
import com.stridelikeaboss.core.network.generated.models.MeColumnPageResponse
import com.stridelikeaboss.core.network.generated.models.MeCommentRequest
import com.stridelikeaboss.core.network.generated.models.MeGoalDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowRequest
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowTokenRequest
import com.stridelikeaboss.core.network.generated.models.MeGoalListResponse
import com.stridelikeaboss.core.network.generated.models.MeMoveToBacklogResponse
import com.stridelikeaboss.core.network.generated.models.MeProgramDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeProgramListResponse
import com.stridelikeaboss.core.network.generated.models.MePromoteRequest
import com.stridelikeaboss.core.network.generated.models.MePromoteResponse
import com.stridelikeaboss.core.network.generated.models.MeResponse
import com.stridelikeaboss.core.network.generated.models.MeSocketTokenResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetListResponse
import com.stridelikeaboss.core.network.generated.models.MeTaskAttachmentResponse
import com.stridelikeaboss.core.network.generated.models.MeTaskDetailResponse
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsResponse
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsUpdate
import com.stridelikeaboss.core.network.generated.models.OAuthRevokeRequest
import com.stridelikeaboss.core.network.generated.models.OAuthTokenRequest
import com.stridelikeaboss.core.network.generated.models.OAuthTokenResponse
import com.stridelikeaboss.core.network.generated.models.RequestReviewChangesRequest
import com.stridelikeaboss.core.network.generated.models.ReviewDetailResponse
import com.stridelikeaboss.core.network.generated.models.ReviewFileDiffResponse
import com.stridelikeaboss.core.network.generated.models.ReviewQueueResponse
import com.stridelikeaboss.core.network.generated.models.TaskCommentEnvelope
import com.stridelikeaboss.core.network.generated.models.UserDeviceList
import com.stridelikeaboss.core.network.generated.models.UserDeviceResponse
import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import java.io.File

/**
 * The Stride API operations the app calls, one per `operationId` tagged
 * `Mobile` or `OAuth` in the contract, with the generated request and response
 * types. Code that reads the API takes this interface, so a test or a preview
 * runs on `FixtureStrideApi` (debug builds only). The real client is
 * [ApiClient.create]'s, over OkHttp; it sends the `X-Stride-App` header
 * itself, so this interface takes none, and failures of the sign-in reach the
 * caller as a [SessionException].
 *
 * A response that does not match its schema fails to decode with an exception
 * (kotlinx.serialization's `SerializationException`, or `DateTimeParseException`
 * for a date with no offset); the repository turns it into a domain error.
 */
public interface StrideApi {
    public suspend fun oauthToken(request: OAuthTokenRequest): OAuthTokenResponse

    public suspend fun oauthRevoke(request: OAuthRevokeRequest)

    public suspend fun getMe(): MeResponse

    public suspend fun listMyDecisions(): DecisionListResponse

    public suspend fun listMyReviews(): ReviewQueueResponse

    public suspend fun getMyReview(taskId: Int): ReviewDetailResponse

    public suspend fun getMyReviewFile(taskId: Int, index: Int, filesVersion: String? = null): ReviewFileDiffResponse

    public suspend fun createMyReviewApprovalChallenge(
        taskId: Int,
        request: ApprovalChallengeRequest
    ): ApprovalChallengeResponse

    public suspend fun approveMyReview(
        taskId: Int,
        request: ApproveReviewRequest,
        idempotencyKey: String? = null
    ): ApprovedReviewResponse

    public suspend fun requestMyReviewChanges(
        taskId: Int,
        request: RequestReviewChangesRequest,
        idempotencyKey: String? = null
    ): ChangesRequestedReviewResponse

    public suspend fun listMyBoards(): MeBoardListResponse

    public suspend fun getMyBoardColumn(id: Int, name: String, page: Int? = null): MeColumnPageResponse

    public suspend fun promoteMyBoardTasks(id: Int, request: MePromoteRequest): MePromoteResponse

    public suspend fun getMyTask(id: Int): MeTaskDetailResponse

    public suspend fun captureMyTask(request: MeCaptureRequest): MeTaskDetailResponse

    /** Sends [photo] with the file's own name, which the task shows. */
    public suspend fun attachPhotoToMyTask(
        id: Int,
        photo: File,
        idempotencyKey: String? = null
    ): MeTaskAttachmentResponse

    /** The file's bytes, in a temporary file the caller deletes; its name is not the attachment's. */
    public suspend fun getMyTaskAttachment(id: Int, attachmentId: Int): File

    public suspend fun commentOnMyTask(id: Int, request: MeCommentRequest): TaskCommentEnvelope

    public suspend fun moveMyTaskToBacklog(id: Int): MeMoveToBacklogResponse

    public suspend fun listMyGoals(filter: GoalFilter? = null, page: Int? = null): MeGoalListResponse

    public suspend fun getMyGoal(id: Int): MeGoalDetailResponse

    public suspend fun getMyGoalAfterGoal(id: Int): MeAfterGoalResponse

    /** Follows the goal on this device, which the server reaches by the device's own push token. */
    public suspend fun followMyGoal(id: Int, request: MeGoalFollowRequest = MeGoalFollowRequest()): MeGoalFollowResponse

    /** For an iPhone's Live Activity; an Android device's push token goes through [updateCurrentDevice]. */
    public suspend fun replaceMyGoalFollowToken(id: Int, request: MeGoalFollowTokenRequest)

    public suspend fun stopFollowingMyGoal(id: Int)

    public suspend fun listMyPrograms(): MeProgramListResponse

    public suspend fun getMyProgram(id: Int): MeProgramDetailResponse

    public suspend fun listMyTargets(): MeTargetListResponse

    public suspend fun getMyTarget(id: Int): MeTargetDetailResponse

    public suspend fun listMyAgents(): MeAgentsResponse

    public suspend fun createMySocketToken(): MeSocketTokenResponse

    public suspend fun getMyNotificationSettings(): NotificationSettingsResponse

    public suspend fun updateMyNotificationSettings(request: NotificationSettingsUpdate): NotificationSettingsResponse

    public suspend fun listMyDevices(): UserDeviceList

    public suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse

    /** The one-time challenge a Play Integrity token is asked for with, as its nonce. */
    public suspend fun createMyDeviceAttestationChallenge(): DeviceAttestationChallengeResponse

    /** From Android the request carries the challenge and Google Play's `integrityToken`. */
    public suspend fun attestMyDevice(request: DeviceAttestationRequest): UserDeviceResponse

    public suspend fun revokeMyDevice(id: Int)

    public suspend fun signOutCurrentDevice()
}
