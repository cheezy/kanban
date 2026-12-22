package com.stridelikeaboss.app.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.stridelikeaboss.app.MainActivity
import com.stridelikeaboss.app.auth.StoredSignIn
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.push.PushNotifier
import com.stridelikeaboss.core.push.RouteKeys
import com.stridelikeaboss.core.push.WidgetRefresher
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import java.time.Clock
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow

/** What the home screen widget reads, what draws it again, and what a tap on it opens. */
@Module
@InstallIn(SingletonComponent::class)
internal object WidgetModule {
    /** Its scope is the process's own: a push asks for a refresh with no screen open. */
    @Provides
    @Singleton
    fun decisionsWidgetRefresher(@ApplicationContext context: Context): DecisionsWidgetRefresher =
        DecisionsWidgetRefresher.create(context, processScope())

    @Provides
    fun widgetRefresher(refresher: DecisionsWidgetRefresher): WidgetRefresher = refresher

    @Provides
    fun decisionsWidgetSource(
        @ApplicationContext context: Context,
        @StoredSignIn signedIn: Flow<Boolean>,
        cache: Cache
    ): DecisionsWidgetSource =
        DecisionsWidgetSource(signedIn, cache, Clock.systemUTC()) { keys -> openIntent(context, keys) }

    @Provides
    @Singleton
    fun widgetSignInWatcher(
        @StoredSignIn signedIn: Flow<Boolean>,
        widgets: WidgetRefresher,
        notifier: PushNotifier
    ): WidgetSignInWatcher = WidgetSignInWatcher(signedIn, widgets, processScope(), onSignedOut = notifier::clear)

    /**
     * Opens the app at [keys], from a widget's row or a notification, on the
     * activity already open when there is one. The data holds every key, only
     * to tell two taps apart: Android takes two intents that differ in their
     * extras alone for the same one.
     */
    fun openIntent(context: Context, keys: RouteKeys): Intent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        val extras = keys.toMap()
        data = Uri.fromParts("stride", extras.entries.joinToString("&"), null)
        for ((name, value) in extras) putExtra(name, value)
    }

    // lesson-ok: the one place it is named; the refresher and the watcher take the scope
    private fun processScope() = CoroutineScope(SupervisorJob() + Dispatchers.Default)
}
