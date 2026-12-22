package com.stridelikeaboss.app.widget

import android.content.Context
import android.content.Intent
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.push.RouteKeys
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import java.time.Clock
import kotlinx.coroutines.flow.Flow

/**
 * What the app gives the widget: whether a sign-in is stored, the cache the
 * widget reads and never fills, and [open], the intent that opens the app at
 * the keys of a tap. [signedIn] must be the token store's own answer: the
 * app's sign-in store wipes the cache when it reads signed out.
 */
public class DecisionsWidgetSource(
    internal val signedIn: Flow<Boolean>,
    internal val cache: Cache,
    internal val clock: Clock,
    internal val open: (RouteKeys) -> Intent
)

/** The widget's way into the app's graph: Android makes a receiver and a widget itself, with no constructor injection. */
@EntryPoint
@InstallIn(SingletonComponent::class)
public interface DecisionsWidgetEntryPoint {
    public fun source(): DecisionsWidgetSource

    public fun refresher(): DecisionsWidgetRefresher
}

internal val Context.decisionsWidget: DecisionsWidgetEntryPoint
    get() = EntryPointAccessors.fromApplication(this, DecisionsWidgetEntryPoint::class.java)
