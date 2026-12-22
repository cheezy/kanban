package com.stridelikeaboss.app

import android.app.Application
import androidx.work.Configuration
import com.stridelikeaboss.app.widget.WidgetSignInWatcher
import com.stridelikeaboss.core.push.FirebaseConfig
import com.stridelikeaboss.core.push.FirebaseSetup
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

    /** Firebase can start the process for its service alone, so it is set up here rather than in the activity. */
    override fun onCreate() {
        super.onCreate()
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
}
