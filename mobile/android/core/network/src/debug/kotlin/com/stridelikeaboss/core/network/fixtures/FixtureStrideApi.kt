package com.stridelikeaboss.core.network.fixtures

import com.stridelikeaboss.core.network.GoalFilter
import com.stridelikeaboss.core.network.StrideApi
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
import java.io.IOException
import java.util.Base64
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.JsonObject

/**
 * Answers [StrideApi] from `mobile/shared/fixtures`, for previews and tests.
 *
 * [replacing] swaps an operation's body, keyed by `operationId`; [unreachable]
 * ones fail with an [IOException], as offline. A key that names no operation, or
 * a replacement for one with no shared fixture, fails at once. [onCall] hears
 * each operation as it is called, before it answers or fails.
 */
public class FixtureStrideApi(
    private val replacing: Map<String, String> = emptyMap(),
    private val unreachable: Set<String> = emptySet(),
    private val onCall: (operationId: String) -> Unit = {}
) : StrideApi {
    init {
        val unknown = (replacing.keys + unreachable) - StrideApiOperations.ids
        require(unknown.isEmpty()) { "No StrideApi operation is named ${unknown.sorted().joinToString()}" }
        val bodiless = replacing.keys.filterNot(SharedFixtures::has)
        require(bodiless.isEmpty()) { "${bodiless.sorted().joinToString()} answers with no JSON body to replace" }
    }

    override suspend fun oauthToken(request: OAuthTokenRequest): OAuthTokenResponse = answer("oauthToken")

    override suspend fun oauthRevoke(request: OAuthRevokeRequest) {
        answer<JsonObject>("oauthRevoke")
    }

    override suspend fun getMe(): MeResponse = answer("getMe")

    override suspend fun listMyDecisions(): DecisionListResponse = answer("listMyDecisions")

    override suspend fun listMyReviews(): ReviewQueueResponse = answer("listMyReviews")

    override suspend fun getMyReview(taskId: Int): ReviewDetailResponse = answer("getMyReview")

    override suspend fun getMyReviewFile(taskId: Int, index: Int, filesVersion: String?): ReviewFileDiffResponse =
        answer("getMyReviewFile")

    override suspend fun createMyReviewApprovalChallenge(
        taskId: Int,
        request: ApprovalChallengeRequest
    ): ApprovalChallengeResponse = answer("createMyReviewApprovalChallenge")

    override suspend fun approveMyReview(
        taskId: Int,
        request: ApproveReviewRequest,
        idempotencyKey: String?
    ): ApprovedReviewResponse = answer("approveMyReview")

    override suspend fun requestMyReviewChanges(
        taskId: Int,
        request: RequestReviewChangesRequest,
        idempotencyKey: String?
    ): ChangesRequestedReviewResponse = answer("requestMyReviewChanges")

    override suspend fun listMyBoards(): MeBoardListResponse = answer("listMyBoards")

    override suspend fun getMyBoardColumn(id: Int, name: String, page: Int?): MeColumnPageResponse =
        answer("getMyBoardColumn")

    override suspend fun promoteMyBoardTasks(id: Int, request: MePromoteRequest): MePromoteResponse =
        answer("promoteMyBoardTasks")

    override suspend fun getMyTask(id: Int): MeTaskDetailResponse = answer("getMyTask")

    override suspend fun captureMyTask(request: MeCaptureRequest): MeTaskDetailResponse = answer("captureMyTask")

    override suspend fun attachPhotoToMyTask(id: Int, photo: File, idempotencyKey: String?): MeTaskAttachmentResponse =
        answer("attachPhotoToMyTask")

    override suspend fun getMyTaskAttachment(id: Int, attachmentId: Int): File {
        call("getMyTaskAttachment")
        return File.createTempFile("attachment", ".png").apply {
            deleteOnExit()
            writeBytes(Base64.getDecoder().decode(TINY_PNG))
        }
    }

    override suspend fun commentOnMyTask(id: Int, request: MeCommentRequest): TaskCommentEnvelope =
        answer("commentOnMyTask")

    override suspend fun moveMyTaskToBacklog(id: Int): MeMoveToBacklogResponse = answer("moveMyTaskToBacklog")

    override suspend fun listMyGoals(filter: GoalFilter?, page: Int?): MeGoalListResponse = answer("listMyGoals")

    override suspend fun getMyGoal(id: Int): MeGoalDetailResponse = answer("getMyGoal")

    override suspend fun getMyGoalAfterGoal(id: Int): MeAfterGoalResponse = answer("getMyGoalAfterGoal")

    override suspend fun followMyGoal(id: Int, request: MeGoalFollowRequest): MeGoalFollowResponse =
        answer("followMyGoal")

    override suspend fun replaceMyGoalFollowToken(id: Int, request: MeGoalFollowTokenRequest) {
        call("replaceMyGoalFollowToken")
    }

    override suspend fun stopFollowingMyGoal(id: Int) {
        call("stopFollowingMyGoal")
    }

    override suspend fun listMyPrograms(): MeProgramListResponse = answer("listMyPrograms")

    override suspend fun getMyProgram(id: Int): MeProgramDetailResponse = answer("getMyProgram")

    override suspend fun listMyTargets(): MeTargetListResponse = answer("listMyTargets")

    override suspend fun getMyTarget(id: Int): MeTargetDetailResponse = answer("getMyTarget")

    override suspend fun listMyAgents(): MeAgentsResponse = answer("listMyAgents")

    override suspend fun createMySocketToken(): MeSocketTokenResponse = answer("createMySocketToken")

    override suspend fun getMyNotificationSettings(): NotificationSettingsResponse = answer("getMyNotificationSettings")

    override suspend fun updateMyNotificationSettings(
        request: NotificationSettingsUpdate
    ): NotificationSettingsResponse = answer("updateMyNotificationSettings")

    override suspend fun listMyDevices(): UserDeviceList = answer("listMyDevices")

    override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse =
        answer("updateCurrentDevice")

    override suspend fun createMyDeviceAttestationChallenge(): DeviceAttestationChallengeResponse =
        answer("createMyDeviceAttestationChallenge")

    override suspend fun attestMyDevice(request: DeviceAttestationRequest): UserDeviceResponse =
        answer("attestMyDevice")

    override suspend fun revokeMyDevice(id: Int) {
        call("revokeMyDevice")
    }

    override suspend fun signOutCurrentDevice() {
        call("signOutCurrentDevice")
    }

    private fun call(operationId: String) {
        onCall(operationId)
        if (operationId in unreachable) throw IOException("$operationId is unreachable")
    }

    private inline fun <reified T> answer(operationId: String): T {
        call(operationId)
        val body = replacing[operationId] ?: SharedFixtures.body(operationId)
        return SharedFixtures.json.decodeFromString(body)
    }

    private companion object {
        /** One transparent pixel, for the download, which has no shared fixture. */
        const val TINY_PNG =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
    }
}
