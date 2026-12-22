package com.stridelikeaboss.app.push

import android.content.Context
import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.core.network.SessionCleanup
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.push.DevicePushRegistration
import com.stridelikeaboss.core.push.NotificationAccess
import com.stridelikeaboss.core.push.PushCleanup
import com.stridelikeaboss.core.push.PushEnvironment
import com.stridelikeaboss.core.push.PushRegistration
import com.stridelikeaboss.core.push.PushStore
import com.stridelikeaboss.core.push.SystemNotificationAccess
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import dagger.multibindings.IntoSet
import javax.inject.Provider
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/** The process's one push registration, which a refused refresh makes forget its token, and what it keeps. */
@Module
@InstallIn(SingletonComponent::class)
internal object PushModule {
    // One store per process: DataStore refuses a second instance on the same file.
    @Provides
    @Singleton
    fun pushStore(@ApplicationContext context: Context): PushStore = PushStore.create(context)

    @Provides
    fun notificationAccess(@ApplicationContext context: Context): NotificationAccess = SystemNotificationAccess(context)

    /** Its scope is the process's own: a token Firebase hands over has no screen to live on. */
    @Provides
    @Singleton
    fun pushRegistration(
        @ApplicationContext context: Context,
        api: StrideApi,
        store: PushStore,
        access: NotificationAccess
    ): PushRegistration = DevicePushRegistration.create(
        context = context,
        api = api,
        store = store,
        access = access,
        environment = PushEnvironment.of(BuildConfig.DEBUG),
        // lesson-ok: the one place it is named; the registration takes the scope
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    )

    /** Through a provider: the registration sends through the client, which holds this cleanup. */
    @Provides
    @IntoSet
    fun pushCleanup(push: Provider<PushRegistration>): SessionCleanup = PushCleanup(push::get)
}
