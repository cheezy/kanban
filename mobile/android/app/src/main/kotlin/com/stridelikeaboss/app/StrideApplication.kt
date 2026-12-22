package com.stridelikeaboss.app

import android.app.Application
import android.content.res.Configuration as ResourcesConfiguration
import androidx.work.Configuration
import com.stridelikeaboss.app.widget.WidgetSignInWatcher
import com.stridelikeaboss.core.push.FirebaseConfig
import com.stridelikeaboss.core.push.FirebaseSetup
import com.stridelikeaboss.core.push.NotificationChannels
import dagger.hilt.android.HiltAndroidApp
import javax.inject.Inject

/** The Hilt application, the root of the app's dependency graph. */
@HiltAndroidApp
internal class StrideApplication :
    Application(),
    Configuration.Provider {
    @Inject
    lateinit var widgetSignIn: WidgetSignInWatcher

    /** WorkManager starts when the widget first asks for it, so an app without the widget stores nothing for it. */
    override val workManagerConfiguration: Configuration get() = Configuration.Builder().build()

    /**
     * Firebase can start the process for its service alone, so it is set up
     * here rather than in the activity, and the notification channels are made
     * before the push that started it is drawn.
     */
    override fun onCreate() {
        super.onCreate()
        NotificationChannels.create(this)
        widgetSignIn.start()
        FirebaseSetup.start(
            this,
            FirebaseConfig.of(
                projectId = BuildConfig.STRIDE_FIREBASE_PROJECT_ID,
                applicationId = BuildConfig.STRIDE_FIREBASE_APP_ID,
                apiKey = BuildConfig.STRIDE_FIREBASE_API_KEY,
                senderId = BuildConfig.STRIDE_FIREBASE_SENDER_ID
            )
        )
    }

    /** The language can change while the app runs, and Android's settings keep the channels' old names until told. */
    override fun onConfigurationChanged(newConfig: ResourcesConfiguration) {
        super.onConfigurationChanged(newConfig)
        NotificationChannels.create(this)
    }
}
