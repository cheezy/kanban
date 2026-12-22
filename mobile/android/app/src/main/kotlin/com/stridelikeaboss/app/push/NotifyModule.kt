package com.stridelikeaboss.app.push

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.NotificationSettingsRepository
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.core.push.PushStore
import com.stridelikeaboss.feature.settings.notify.NotifyServices
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.util.Optional
import java.util.TimeZone
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull

/**
 * A debug build's stub of the notifications prompt, for a launch the stub
 * sign-in answers. A release build binds none.
 */
internal fun interface StubNotifySource {
    /** The stub for the sign-in stub named [mode], answering as [answer] names, or null when [mode] names none. */
    fun services(mode: String?, answer: String?): NotifyServices?
}

/**
 * What the notifications prompt runs on: the settings through the one API
 * client, the process's push registration and its store, or a debug build's
 * stub when the launch names one.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class NotifyModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubNotify(): StubNotifySource

    companion object {
        /** Says how a debug build's stubbed prompt answers; without it a stubbed launch shows no prompt. */
        const val STUB_EXTRA = "stride.stubNotify"

        @Provides
        fun notifyServices(
            stub: Optional<StubNotifySource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            push: Provider<PushRegistration>,
            answers: Provider<PushStore>,
            access: Provider<NotificationAccess>
        ): NotifyServices = stub.getOrNull()
            ?.services(launch.get<String>(SignInViewModel.STUB_EXTRA), launch.get<String>(STUB_EXTRA))
            ?: NotifyServices(
                settings = NotificationSettingsRepository.create(api.get()),
                push = push.get(),
                answers = answers.get(),
                access = access.get(),
                deviceZone = { TimeZone.getDefault().id }
            )
    }
}
