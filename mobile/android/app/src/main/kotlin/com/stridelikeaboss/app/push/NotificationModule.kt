package com.stridelikeaboss.app.push

import android.content.Context
import com.stridelikeaboss.app.widget.WidgetModule
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.push.PushNotifier
import com.stridelikeaboss.core.push.TapIntents
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent

/** What shows a push; a tap on one opens the app as a tap on the widget does. */
@Module
@InstallIn(SingletonComponent::class)
internal object NotificationModule {
    @Provides
    fun tapIntents(@ApplicationContext context: Context): TapIntents =
        TapIntents { keys -> WidgetModule.openIntent(context, keys) }

    @Provides
    fun pushNotifier(@ApplicationContext context: Context, session: SessionTokens, taps: TapIntents): PushNotifier =
        PushNotifier(context, session, taps)
}
