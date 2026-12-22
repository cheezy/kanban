package com.stridelikeaboss.core.push

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions

/** The Firebase project this build sends its push token to, from the values the build was given. */
public class FirebaseConfig private constructor(
    internal val projectId: String,
    internal val applicationId: String,
    internal val apiKey: String,
    internal val senderId: String
) {
    public companion object {
        /** The project, or null when a value is blank: a build given none makes no token. */
        public fun of(projectId: String, applicationId: String, apiKey: String, senderId: String): FirebaseConfig? =
            if (listOf(projectId, applicationId, apiKey, senderId).any(String::isBlank)) {
                null
            } else {
                FirebaseConfig(projectId, applicationId, apiKey, senderId)
            }
    }
}

/**
 * Starts Firebase from the build's own values, in place of Firebase's provider,
 * which reads a `google-services.json` this repository does not hold.
 */
public object FirebaseSetup {
    /** Starts Firebase once in the process; with no [config] it does nothing. */
    public fun start(context: Context, config: FirebaseConfig?) {
        if (config == null || FirebaseApp.getApps(context).isNotEmpty()) return
        FirebaseApp.initializeApp(
            context,
            FirebaseOptions.Builder()
                .setProjectId(config.projectId)
                .setApplicationId(config.applicationId)
                .setApiKey(config.apiKey)
                .setGcmSenderId(config.senderId)
                .build()
        )
    }
}
