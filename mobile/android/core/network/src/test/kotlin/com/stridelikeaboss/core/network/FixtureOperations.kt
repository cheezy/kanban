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
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowResponse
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
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.serializer

/** One operation's call through [StrideApi], and the serializer its answer encodes with. */
internal class FixtureCall<T>(val serializer: KSerializer<T>, val call: suspend StrideApi.() -> T)

/**
 * The [StrideApi] call that decodes each shared fixture, keyed by the
 * fixture's name, its `operationId`. The arguments are placeholders: a fixture
 * answers whatever is asked. `oauthRevoke` answers `{}`, which is how `Unit`
 * encodes.
 */
internal object FixtureOperations {
    val oauthRevokeRequest =
        OAuthRevokeRequest(token = "x", clientId = OAuthRevokeRequest.ClientId.stride_android)

    private val calls: Map<String, FixtureCall<*>> =
        mapOf(
            "approveMyReview" to
                FixtureCall(ApprovedReviewResponse.serializer()) {
                    approveMyReview(1, ApproveReviewRequest(reviewRequestedAt = null, nonce = "n", signature = "s"))
                },
            "attachPhotoToMyTask" to
                FixtureCall(MeTaskAttachmentResponse.serializer()) { attachPhotoToMyTask(1, File("example.jpg")) },
            "attestMyDevice" to
                FixtureCall(UserDeviceResponse.serializer()) {
                    attestMyDevice(DeviceAttestationRequest(challenge = "c", keyId = "k", attestation = "a"))
                },
            "captureMyTask" to
                FixtureCall(MeTaskDetailResponse.serializer()) {
                    captureMyTask(MeCaptureRequest(boardId = 1, type = MeCaptureRequest.Type.work, title = "t"))
                },
            "commentOnMyTask" to
                FixtureCall(TaskCommentEnvelope.serializer()) { commentOnMyTask(1, MeCommentRequest(content = "c")) },
            "createMyDeviceAttestationChallenge" to
                FixtureCall(DeviceAttestationChallengeResponse.serializer()) { createMyDeviceAttestationChallenge() },
            "createMyReviewApprovalChallenge" to
                FixtureCall(ApprovalChallengeResponse.serializer()) {
                    createMyReviewApprovalChallenge(1, ApprovalChallengeRequest(reviewFingerprint = "f"))
                },
            "createMySocketToken" to FixtureCall(MeSocketTokenResponse.serializer()) { createMySocketToken() },
            "followMyGoal" to FixtureCall(MeGoalFollowResponse.serializer()) { followMyGoal(1) },
            "getMe" to FixtureCall(MeResponse.serializer()) { getMe() },
            "getMyBoardColumn" to FixtureCall(MeColumnPageResponse.serializer()) { getMyBoardColumn(1, "ready") },
            "getMyGoal" to FixtureCall(MeGoalDetailResponse.serializer()) { getMyGoal(1) },
            "getMyGoalAfterGoal" to FixtureCall(MeAfterGoalResponse.serializer()) { getMyGoalAfterGoal(1) },
            "getMyNotificationSettings" to
                FixtureCall(NotificationSettingsResponse.serializer()) { getMyNotificationSettings() },
            "getMyProgram" to FixtureCall(MeProgramDetailResponse.serializer()) { getMyProgram(1) },
            "getMyReview" to FixtureCall(ReviewDetailResponse.serializer()) { getMyReview(1) },
            "getMyReviewFile" to FixtureCall(ReviewFileDiffResponse.serializer()) { getMyReviewFile(1, 0) },
            "getMyTarget" to FixtureCall(MeTargetDetailResponse.serializer()) { getMyTarget(1) },
            "getMyTask" to FixtureCall(MeTaskDetailResponse.serializer()) { getMyTask(1) },
            "listMyAgents" to FixtureCall(MeAgentsResponse.serializer()) { listMyAgents() },
            "listMyBoards" to FixtureCall(MeBoardListResponse.serializer()) { listMyBoards() },
            "listMyDecisions" to FixtureCall(DecisionListResponse.serializer()) { listMyDecisions() },
            "listMyDevices" to FixtureCall(UserDeviceList.serializer()) { listMyDevices() },
            "listMyGoals" to FixtureCall(MeGoalListResponse.serializer()) { listMyGoals(GoalFilter.Done) },
            "listMyPrograms" to FixtureCall(MeProgramListResponse.serializer()) { listMyPrograms() },
            "listMyReviews" to FixtureCall(ReviewQueueResponse.serializer()) { listMyReviews() },
            "listMyTargets" to FixtureCall(MeTargetListResponse.serializer()) { listMyTargets() },
            "moveMyTaskToBacklog" to FixtureCall(MeMoveToBacklogResponse.serializer()) { moveMyTaskToBacklog(1) },
            "oauthRevoke" to FixtureCall(Unit.serializer()) { oauthRevoke(oauthRevokeRequest) },
            "oauthToken" to
                FixtureCall(OAuthTokenResponse.serializer()) {
                    oauthToken(
                        OAuthTokenRequest(
                            grantType = OAuthTokenRequest.GrantType.refresh_token,
                            clientId = OAuthTokenRequest.ClientId.stride_android
                        )
                    )
                },
            "promoteMyBoardTasks" to
                FixtureCall(MePromoteResponse.serializer()) {
                    promoteMyBoardTasks(1, MePromoteRequest(taskIds = listOf(1)))
                },
            "requestMyReviewChanges" to
                FixtureCall(ChangesRequestedReviewResponse.serializer()) {
                    requestMyReviewChanges(1, RequestReviewChangesRequest(reviewRequestedAt = null, notes = "n"))
                },
            "updateCurrentDevice" to
                FixtureCall(UserDeviceResponse.serializer()) { updateCurrentDevice(UserDeviceUpdate()) },
            "updateMyNotificationSettings" to
                FixtureCall(NotificationSettingsResponse.serializer()) {
                    updateMyNotificationSettings(NotificationSettingsUpdate())
                }
        )

    val names: Set<String> get() = calls.keys

    fun call(operationId: String): FixtureCall<*>? = calls[operationId]
}
