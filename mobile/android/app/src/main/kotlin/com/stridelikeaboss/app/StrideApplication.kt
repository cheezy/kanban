package com.stridelikeaboss.app

import android.app.Application
import com.stridelikeaboss.core.push.FirebaseConfig
import com.stridelikeaboss.core.push.FirebaseSetup
import dagger.hilt.android.HiltAndroidApp

/** The Hilt application, the root of the app's dependency graph. */
@HiltAndroidApp
internal class StrideApplication : Application() {
    /** Firebase can start the process for its service alone, so it is set up here rather than in the activity. */
    override fun onCreate() {
        super.onCreate()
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
