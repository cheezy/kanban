package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.apis.MobileApi
import com.stridelikeaboss.core.network.generated.apis.OAuthApi
import com.stridelikeaboss.core.network.generated.models.ApprovalChallengeRequest
import com.stridelikeaboss.core.network.generated.models.ApprovalChallengeResponse
import com.stridelikeaboss.core.network.generated.models.ApproveReviewRequest
import com.stridelikeaboss.core.network.generated.models.ApprovedReviewResponse
import com.stridelikeaboss.core.network.generated.models.ChangesRequestedReviewResponse
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAfterGoalResponse
import com.stridelikeaboss.core.network.generated.models.MeAgentsResponse
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest
import com.stridelikeaboss.core.network.generated.models.MeColumnPageResponse
import com.stridelikeaboss.core.network.generated.models.MeCommentRequest
import com.stridelikeaboss.core.network.generated.models.MeGoalDetailResponse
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
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/**
 * [StrideApi] over the generated `MobileApi` and `OAuthApi`, whose every call
 * an OkHttp interceptor answers with [body] and no network. It runs each
 * fixture through the generated methods' own return types and decoding, which
 * `FixtureStrideApi` skips. The real client (W2828) adds the header, the token
 * and a dispatcher; this one is for that check only.
 */
internal class GeneratedClientStrideApi(body: String) : StrideApi {
    private val client =
        OkHttpClient.Builder()
            .addInterceptor { chain ->
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(body.toResponseBody("application/json".toMediaType()))
                    .build()
            }
            .build()
    private val mobile = MobileApi(BASE, client)
    private val oauth = OAuthApi(BASE, client)

    override suspend fun oauthToken(request: OAuthTokenRequest): OAuthTokenResponse = oauth.oauthToken(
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

    override suspend fun oauthRevoke(request: OAuthRevokeRequest) {
        oauth.oauthRevoke(
            token = request.token,
            clientId = wire(request.clientId.value, OAuthApi.ClientIdOauthRevoke::value)!!,
            tokenTypeHint = request.tokenTypeHint
        )
    }

    override suspend fun getMe(): MeResponse = mobile.getMe()

    override suspend fun listMyDecisions(): DecisionListResponse = mobile.listMyDecisions()

    override suspend fun listMyReviews(): ReviewQueueResponse = mobile.listMyReviews()

    override suspend fun getMyReview(taskId: Int): ReviewDetailResponse = mobile.getMyReview(taskId)

    override suspend fun getMyReviewFile(taskId: Int, index: Int, filesVersion: String?): ReviewFileDiffResponse =
        mobile.getMyReviewFile(taskId, index, filesVersion)

    override suspend fun createMyReviewApprovalChallenge(
        taskId: Int,
        request: ApprovalChallengeRequest
    ): ApprovalChallengeResponse = mobile.createMyReviewApprovalChallenge(taskId, request)

    override suspend fun approveMyReview(
        taskId: Int,
        request: ApproveReviewRequest,
        idempotencyKey: String?
    ): ApprovedReviewResponse = mobile.approveMyReview(taskId, request, idempotencyKey = idempotencyKey)

    override suspend fun requestMyReviewChanges(
        taskId: Int,
        request: RequestReviewChangesRequest,
        idempotencyKey: String?
    ): ChangesRequestedReviewResponse = mobile.requestMyReviewChanges(taskId, request, idempotencyKey = idempotencyKey)

    override suspend fun listMyBoards(): MeBoardListResponse = mobile.listMyBoards()

    override suspend fun getMyBoardColumn(id: Int, name: String, page: Int?): MeColumnPageResponse =
        mobile.getMyBoardColumn(id, name, page)

    override suspend fun promoteMyBoardTasks(id: Int, request: MePromoteRequest): MePromoteResponse =
        mobile.promoteMyBoardTasks(id, request)

    override suspend fun getMyTask(id: Int): MeTaskDetailResponse = mobile.getMyTask(id)

    override suspend fun captureMyTask(request: MeCaptureRequest): MeTaskDetailResponse = mobile.captureMyTask(request)

    override suspend fun commentOnMyTask(id: Int, request: MeCommentRequest): TaskCommentEnvelope =
        mobile.commentOnMyTask(id, request)

    override suspend fun moveMyTaskToBacklog(id: Int): MeMoveToBacklogResponse = mobile.moveMyTaskToBacklog(id)

    override suspend fun listMyGoals(filter: GoalFilter?, page: Int?): MeGoalListResponse =
        mobile.listMyGoals(wire(filter?.value, MobileApi.FilterListMyGoals::value), page)

    override suspend fun getMyGoal(id: Int): MeGoalDetailResponse = mobile.getMyGoal(id)

    override suspend fun getMyGoalAfterGoal(id: Int): MeAfterGoalResponse = mobile.getMyGoalAfterGoal(id)

    override suspend fun listMyPrograms(): MeProgramListResponse = mobile.listMyPrograms()

    override suspend fun getMyProgram(id: Int): MeProgramDetailResponse = mobile.getMyProgram(id)

    override suspend fun listMyTargets(): MeTargetListResponse = mobile.listMyTargets()

    override suspend fun getMyTarget(id: Int): MeTargetDetailResponse = mobile.getMyTarget(id)

    override suspend fun listMyAgents(): MeAgentsResponse = mobile.listMyAgents()

    override suspend fun createMySocketToken(): MeSocketTokenResponse = mobile.createMySocketToken()

    override suspend fun getMyNotificationSettings(): NotificationSettingsResponse = mobile.getMyNotificationSettings()

    override suspend fun updateMyNotificationSettings(
        request: NotificationSettingsUpdate
    ): NotificationSettingsResponse = mobile.updateMyNotificationSettings(request)

    override suspend fun listMyDevices(): UserDeviceList = mobile.listMyDevices()

    override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse =
        mobile.updateCurrentDevice(request)

    override suspend fun revokeMyDevice(id: Int) {
        mobile.revokeMyDevice(id)
    }

    override suspend fun signOutCurrentDevice() {
        mobile.signOutCurrentDevice()
    }

    private companion object {
        const val BASE = "http://stride.test"

        /** The generated enum case whose wire value is [value]. */
        inline fun <reified E : Enum<E>> wire(value: String?, wireOf: (E) -> String): E? =
            value?.let { enumValues<E>().single { case -> wireOf(case) == it } }
    }
}
