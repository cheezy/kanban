package com.stridelikeaboss.app.settings

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.auth.SessionClear
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.SettingsRepository
import com.stridelikeaboss.core.data.StoredDeviceSession
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.feature.settings.DeviceSignOut
import com.stridelikeaboss.feature.settings.SettingsServices
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.util.Optional
import java.util.TimeZone
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull
import kotlinx.coroutines.CoroutineDispatcher

/** A debug build's stub of Settings, for a launch the stub sign-in answers. A release build binds none. */
internal fun interface StubSettingsSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun services(mode: String?): SettingsServices?
}

/**
 * What Settings runs on: the one API client, cache, push registration and
 * token store, or a debug build's stub when the launch names one, which then
 * signs out of the stub alone.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class SettingsModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubSettings(): StubSettingsSource

    companion object {
        @Provides
        fun settingsServices(
            stub: Optional<StubSettingsSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            push: Provider<PushRegistration>,
            session: Provider<SessionClear>,
            @IoDispatcher io: CoroutineDispatcher
        ): SettingsServices = stub.getOrNull()?.services(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: SettingsServices(
                source = SettingsRepository.create(api.get(), cache.get(), connectivity.get()),
                signOut = DeviceSignOut(push.get(), StoredDeviceSession(api.get(), cache.get(), session.get())),
                deviceZone = { TimeZone.getDefault().id },
                zoneDispatcher = io
            )
    }
}
