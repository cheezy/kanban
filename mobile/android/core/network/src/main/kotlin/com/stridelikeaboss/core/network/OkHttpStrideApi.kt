package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.apis.MobileApi
import com.stridelikeaboss.core.network.generated.apis.OAuthApi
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
import java.io.InterruptedIOException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.SerializationException
import okhttp3.Call

/**
 * [StrideApi] over the generated `MobileApi` and `OAuthApi`, whose calls block:
 * each runs on [io], and cancelling the caller interrupts it. [client] is the
 * API client's OkHttp client, with the version header, the token, the refresh
 * and the read retry.
 */
internal class OkHttpStrideApi(baseUrl: String, client: Call.Factory, private val io: CoroutineDispatcher) : StrideApi {
    init {
        // The generated client builds its Json at its first request; this sets it up before that.
        StrideJsonSetup.json
    }

    private val mobile = MobileApi(baseUrl, client)
    private val oauth = OAuthApi(baseUrl, client)

    override suspend fun oauthToken(request: OAuthTokenRequest): OAuthTokenResponse = call {
        oauth.oauthToken(
            grantType = wire(request.grantType.value, OAuthApi.GrantTypeOauthToken::value)!!,
            clientId = wire(request.clientId.value, OAuthApi.ClientIdOauthToken::value)!!,
            code = request.code,
            codeVerifier = request.codeVerifier,
            redirectUri = wire(request.redirectUri?.value, OAuthApi.RedirectUriOauthToken::value),
            refreshToken = request.refreshToken,
            platform = wire(request.platform?.value, OAuthApi.PlatformOauthToken::value),
            deviceClass = wire(request.deviceClass?.value, OAuthApi.DeviceClassOauthToken::value),
            model = request.model,
            osVersion = request.osVersion,
            appVersion = request.appVersion,
            locale = request.locale,
            timeZone = request.timeZone,
            approvalPublicKey = request.approvalPublicKey
        )
    }

    override suspend fun oauthRevoke(request: OAuthRevokeRequest): Unit = call {
        oauth.oauthRevoke(
            token = request.token,
            clientId = wire(request.clientId.value, OAuthApi.ClientIdOauthRevoke::value)!!,
            tokenTypeHint = request.tokenTypeHint
        )
    }

    override suspend fun getMe(): MeResponse = call {
        mobile.getMe()
    }

    override suspend fun listMyDecisions(): DecisionListResponse = call {
        mobile.listMyDecisions()
    }

    override suspend fun listMyReviews(): ReviewQueueResponse = call {
        mobile.listMyReviews()
    }

    override suspend fun getMyReview(taskId: Int): ReviewDetailResponse = call {
        mobile.getMyReview(taskId)
    }

    override suspend fun getMyReviewFile(taskId: Int, index: Int, filesVersion: String?): ReviewFileDiffResponse =
        call {
            mobile.getMyReviewFile(taskId, index, filesVersion)
        }

    override suspend fun createMyReviewApprovalChallenge(
        taskId: Int,
        request: ApprovalChallengeRequest
    ): ApprovalChallengeResponse = call {
        mobile.createMyReviewApprovalChallenge(taskId, request)
    }

    override suspend fun approveMyReview(
        taskId: Int,
        request: ApproveReviewRequest,
        idempotencyKey: String?
    ): ApprovedReviewResponse = call {
        mobile.approveMyReview(taskId, request, idempotencyKey = idempotencyKey)
    }

    override suspend fun requestMyReviewChanges(
        taskId: Int,
        request: RequestReviewChangesRequest,
        idempotencyKey: String?
    ): ChangesRequestedReviewResponse = call {
        mobile.requestMyReviewChanges(taskId, request, idempotencyKey = idempotencyKey)
    }

    override suspend fun listMyBoards(): MeBoardListResponse = call {
        mobile.listMyBoards()
    }

    override suspend fun getMyBoardColumn(id: Int, name: String, page: Int?): MeColumnPageResponse = call {
        mobile.getMyBoardColumn(id, name, page)
    }

    override suspend fun promoteMyBoardTasks(id: Int, request: MePromoteRequest): MePromoteResponse = call {
        mobile.promoteMyBoardTasks(id, request)
    }

    override suspend fun getMyTask(id: Int): MeTaskDetailResponse = call {
        mobile.getMyTask(id)
    }

    override suspend fun captureMyTask(request: MeCaptureRequest): MeTaskDetailResponse = call {
        mobile.captureMyTask(request)
    }

    override suspend fun attachPhotoToMyTask(id: Int, photo: File, idempotencyKey: String?): MeTaskAttachmentResponse =
        call {
            mobile.attachPhotoToMyTask(id, photo, idempotencyKey = idempotencyKey)
        }

    override suspend fun getMyTaskAttachment(id: Int, attachmentId: Int): File = call {
        mobile.getMyTaskAttachment(id, attachmentId)
    }

    override suspend fun commentOnMyTask(id: Int, request: MeCommentRequest): TaskCommentEnvelope = call {
        mobile.commentOnMyTask(id, request)
    }

    override suspend fun moveMyTaskToBacklog(id: Int): MeMoveToBacklogResponse = call {
        mobile.moveMyTaskToBacklog(id)
    }

    override suspend fun listMyGoals(filter: GoalFilter?, page: Int?): MeGoalListResponse = call {
        mobile.listMyGoals(wire(filter?.value, MobileApi.FilterListMyGoals::value), page)
    }

    override suspend fun getMyGoal(id: Int): MeGoalDetailResponse = call {
        mobile.getMyGoal(id)
    }

    override suspend fun getMyGoalAfterGoal(id: Int): MeAfterGoalResponse = call {
        mobile.getMyGoalAfterGoal(id)
    }

    override suspend fun followMyGoal(id: Int, request: MeGoalFollowRequest): MeGoalFollowResponse = call {
        mobile.followMyGoal(id, request)
    }

    override suspend fun replaceMyGoalFollowToken(id: Int, request: MeGoalFollowTokenRequest): Unit = call {
        mobile.replaceMyGoalFollowToken(id, request)
    }

    override suspend fun stopFollowingMyGoal(id: Int): Unit = call {
        mobile.stopFollowingMyGoal(id)
    }

    override suspend fun listMyPrograms(): MeProgramListResponse = call {
        mobile.listMyPrograms()
    }

    override suspend fun getMyProgram(id: Int): MeProgramDetailResponse = call {
        mobile.getMyProgram(id)
    }

    override suspend fun listMyTargets(): MeTargetListResponse = call {
        mobile.listMyTargets()
    }

    override suspend fun getMyTarget(id: Int): MeTargetDetailResponse = call {
        mobile.getMyTarget(id)
    }

    override suspend fun listMyAgents(): MeAgentsResponse = call {
        mobile.listMyAgents()
    }

    override suspend fun createMySocketToken(): MeSocketTokenResponse = call {
        mobile.createMySocketToken()
    }

    override suspend fun getMyNotificationSettings(): NotificationSettingsResponse = call {
        mobile.getMyNotificationSettings()
    }

    override suspend fun updateMyNotificationSettings(
        request: NotificationSettingsUpdate
    ): NotificationSettingsResponse = call {
        mobile.updateMyNotificationSettings(request)
    }

    override suspend fun listMyDevices(): UserDeviceList = call {
        mobile.listMyDevices()
    }

    override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse = call {
        mobile.updateCurrentDevice(request)
    }

    override suspend fun createMyDeviceAttestationChallenge(): DeviceAttestationChallengeResponse = call {
        mobile.createMyDeviceAttestationChallenge()
    }

    override suspend fun attestMyDevice(request: DeviceAttestationRequest): UserDeviceResponse = call {
        mobile.attestMyDevice(request)
    }

    override suspend fun revokeMyDevice(id: Int): Unit = call {
        mobile.revokeMyDevice(id)
    }

    override suspend fun signOutCurrentDevice(): Unit = call {
        mobile.signOutCurrentDevice()
    }

    /**
     * OkHttp turns the interrupt of a cancelled call into an
     * [InterruptedIOException]; the caller gets its cancellation instead, so a
     * cancelled screen never sees it as a failure.
     *
     * The generated client reads a 2xx answer with an empty body as null and
     * then casts it to the answer's type; the caller gets a body that does
     * not decode instead, as for any other answer the app cannot read.
     */
    private suspend fun <T> call(block: () -> T): T = try {
        runInterruptible(io, block)
    } catch (e: InterruptedIOException) {
        currentCoroutineContext().ensureActive()
        throw e
    } catch (e: NullPointerException) {
        throw SerializationException("The answer had no body", e)
    }

    private companion object {
        /** The generated enum case whose wire value is [value]. */
        inline fun <reified E : Enum<E>> wire(value: String?, wireOf: (E) -> String): E? =
            value?.let { enumValues<E>().single { case -> wireOf(case) == it } }
    }
}
