package com.stridelikeaboss.app.review

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.ReviewFileRepository
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewQueueRepository
import com.stridelikeaboss.core.data.ReviewQueueSource
import com.stridelikeaboss.core.data.ReviewRepository
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.live.LiveChannel
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.time.Clock
import java.util.Optional
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull

/**
 * A debug build's stub of the review queue, from the fixtures the stub
 * sign-in answers from. A release build binds none.
 */
internal fun interface StubReviewQueueSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun reviewQueue(mode: String?): ReviewQueueSource?
}

/** A debug build's stub of a review, from the same fixtures. A release build binds none. */
internal fun interface StubReviewSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun review(mode: String?): ReviewSource?
}

/** A debug build's stub of a review's files, from the same fixtures. A release build binds none. */
internal fun interface StubReviewFileSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun reviewFile(mode: String?): ReviewFileSource?
}

/**
 * What the Review queue, a review and its files read: through the one API client, cache and live
 * channel, or a debug build's stub when the launch names one. The clock is
 * NowModule's, which the same component already provides.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class ReviewModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubReviewQueue(): StubReviewQueueSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubReview(): StubReviewSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubReviewFile(): StubReviewFileSource

    companion object {
        @Provides
        fun reviewQueue(
            stub: Optional<StubReviewQueueSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            channel: Provider<LiveChannel>,
            connectivity: Provider<Connectivity>,
            server: ServerConfig,
            clock: Clock
        ): ReviewQueueSource = stub.getOrNull()?.reviewQueue(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: ReviewQueueRepository.create(
                api.get(),
                cache.get(),
                channel.get(),
                connectivity.get(),
                server.origin,
                clock
            )

        @Provides
        fun review(
            stub: Optional<StubReviewSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): ReviewSource = stub.getOrNull()?.review(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: ReviewRepository.create(api.get(), cache.get(), connectivity.get(), clock)

        @Provides
        fun reviewFile(
            stub: Optional<StubReviewFileSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            review: Provider<ReviewSource>,
            clock: Clock
        ): ReviewFileSource = stub.getOrNull()?.reviewFile(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: ReviewFileRepository.create(api.get(), cache.get(), connectivity.get(), review.get(), clock)
    }
}
