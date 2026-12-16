package com.stridelikeaboss.app.review

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.auth.ApprovalSigner
import com.stridelikeaboss.core.auth.ApprovalSigning
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.data.ApprovalRepository
import com.stridelikeaboss.core.data.ApprovalSource
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.ChangesSource
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.ReviewFileRepository
import com.stridelikeaboss.core.data.ReviewFileSource
import com.stridelikeaboss.core.data.ReviewQueueRepository
import com.stridelikeaboss.core.data.ReviewQueueSource
import com.stridelikeaboss.core.data.ReviewRepository
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.data.changesSource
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
import kotlinx.coroutines.CoroutineDispatcher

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

/** A debug build's stub of an approval's requests, from no server at all. A release build binds none. */
internal fun interface StubApprovalSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun approval(mode: String?): ApprovalSource?
}

/** A debug build's stub of a request for changes, from no server at all. A release build binds none. */
internal fun interface StubChangesSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun changes(mode: String?): ChangesSource?
}

/** A debug build's stub of the approval's signing, with no prompt and no key. A release build binds none. */
internal fun interface StubApprovalSigning {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun signing(mode: String?): ApprovalSigning?
}

/**
 * What the Review queue, a review, its files and its decisions read: through the one API client, cache and live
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

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubApproval(): StubApprovalSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubApprovalSigning(): StubApprovalSigning

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubChanges(): StubChangesSource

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

        @Provides
        fun approval(
            stub: Optional<StubApprovalSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>
        ): ApprovalSource = stub.getOrNull()?.approval(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: ApprovalRepository.create(api.get(), cache.get())

        @Provides
        fun changes(
            stub: Optional<StubChangesSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>
        ): ChangesSource = stub.getOrNull()?.changes(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: changesSource(api.get(), cache.get())

        /** The Keystore calls run on the client's threads, and the prompt over the activity on screen. */
        @Provides
        fun approvalSigning(
            stub: Optional<StubApprovalSigning>,
            launch: SavedStateHandle,
            unlocker: ActivityUnlocker,
            @IoDispatcher io: CoroutineDispatcher
        ): ApprovalSigning = stub.getOrNull()?.signing(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: ApprovalSigner(unlocker, io)
    }
}
