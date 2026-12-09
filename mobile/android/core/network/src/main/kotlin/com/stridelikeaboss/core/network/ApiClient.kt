package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.SessionTokens
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import okhttp3.OkHttpClient

/**
 * Builds the app's one API client. Make one per process: two would refresh the
 * same token twice, and the server revokes the device for a reused refresh
 * token.
 *
 * Every request carries [version]; a 426, the refresh's included, sets
 * [update]; a refused token is refreshed once and the request repeated; a read
 * is repeated once after a server restart, and a write never; no redirect is
 * followed; and nothing is logged.
 */
public object ApiClient {
    private const val READ_RETRY_PAUSE_MILLIS = 1_000L

    public fun create(
        baseUrl: String,
        version: AppVersion?,
        tokens: SessionTokens,
        update: AppUpdateState,
        cleanups: Set<SessionCleanup>,
        io: CoroutineDispatcher
    ): StrideApi = create(baseUrl, version, tokens, update, cleanups, io, readRetry())

    /** The read retry [create] uses; a test passes [sleep] to see the pause without waiting it. */
    internal fun readRetry(sleep: (Long) -> Unit = Thread::sleep): ReadRetryInterceptor =
        ReadRetryInterceptor(READ_RETRY_PAUSE_MILLIS, sleep)

    internal fun create(
        baseUrl: String,
        version: AppVersion?,
        tokens: SessionTokens,
        update: AppUpdateState,
        cleanups: Set<SessionCleanup>,
        io: CoroutineDispatcher,
        readRetry: ReadRetryInterceptor
    ): StrideApi {
        val base = baseClient(version, update)
        val coordinator = RefreshCoordinator(tokens, OAuthTokenRefresher(baseUrl, base), cleanups, refreshThread())
        val client = base.newBuilder()
            .addInterceptor(readRetry)
            .addInterceptor(BearerInterceptor(coordinator))
            .authenticator(TokenAuthenticator(coordinator))
            .build()
        return OkHttpStrideApi(baseUrl, client, io)
    }

    /**
     * The refresh's own thread, apart from [io]: the interceptor and the
     * authenticator block an [io] thread while they wait for the refresh. A
     * daemon thread, so it never keeps a process alive.
     */
    private fun refreshThread(): CoroutineDispatcher = Executors.newSingleThreadExecutor { task ->
        Thread(task, "stride-token-refresh").apply { isDaemon = true }
    }.asCoroutineDispatcher()

    /** The client the refresh goes through: the version header and the 426 check, no token. */
    private fun baseClient(version: AppVersion?, update: AppUpdateState): OkHttpClient = OkHttpClient.Builder()
        .followRedirects(false)
        .retryOnConnectionFailure(false)
        .addInterceptor(AppVersionInterceptor(version))
        .addInterceptor(UpdateRequiredInterceptor(update))
        .addNetworkInterceptor(RetryAfterStripper())
        .build()
}
