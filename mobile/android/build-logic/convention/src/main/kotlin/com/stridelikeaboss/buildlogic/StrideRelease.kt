package com.stridelikeaboss.buildlogic

import com.android.build.api.dsl.ApplicationExtension
import com.github.triplet.gradle.androidpublisher.ReleaseStatus
import com.github.triplet.gradle.androidpublisher.ResolutionStrategy
import com.github.triplet.gradle.play.PlayPublisherExtension
import org.gradle.api.GradleException
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure

private const val STORE_FILE = "STRIDE_UPLOAD_STORE_FILE"
private const val STORE_PASSWORD = "STRIDE_UPLOAD_STORE_PASSWORD"
private const val KEY_ALIAS = "STRIDE_UPLOAD_KEY_ALIAS"
private const val KEY_PASSWORD = "STRIDE_UPLOAD_KEY_PASSWORD"
private const val PLAY_CREDENTIALS_FILE = "STRIDE_PLAY_CREDENTIALS_FILE"

/**
 * Signs the release build with the upload key and lets it go to Google Play's
 * internal testing track, from environment variables alone
 * (docs/android-release.md). A build given none of them is unsigned and
 * uploads nothing. A refusal names the variable and never what it holds.
 */
internal fun Project.configureStrideRelease() {
    val signing = listOf(STORE_FILE, STORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD).associateWith(::variable)
    val missing = signing.filterValues(String::isEmpty).keys
    val signed = missing.isEmpty()
    if (!signed && missing.size < signing.size) {
        throw GradleException("The release signing also needs ${missing.joinToString()}")
    }
    val credentials = variable(PLAY_CREDENTIALS_FILE)
    if (credentials.isNotEmpty() && !signed) {
        throw GradleException("$PLAY_CREDENTIALS_FILE is set, but the release signing is not")
    }

    if (signed) signRelease(signing)
    configurePlayUpload(credentials)
}

private fun Project.signRelease(signing: Map<String, String>) {
    val store = existingFile(STORE_FILE, signing.getValue(STORE_FILE))
    extensions.configure<ApplicationExtension> {
        val upload = signingConfigs.create("upload") {
            storeFile = store
            storePassword = signing.getValue(STORE_PASSWORD)
            keyAlias = signing.getValue(KEY_ALIAS)
            keyPassword = signing.getValue(KEY_PASSWORD)
        }
        buildTypes.getByName("release") { signingConfig = upload }
    }
}

/**
 * AUTO asks Google Play for the next version code while the release manifest
 * is made, which the JVM tests and lint read too, so the plugin is on only
 * when the build is given the Play credentials.
 */
private fun Project.configurePlayUpload(credentials: String) {
    pluginManager.apply("com.github.triplet.play")
    extensions.configure<PlayPublisherExtension> {
        enabled.set(credentials.isNotEmpty())
        if (credentials.isNotEmpty()) {
            serviceAccountCredentials.set(existingFile(PLAY_CREDENTIALS_FILE, credentials))
        }
        track.set("internal")
        // Google Play takes only a draft release from an app it has not reviewed yet.
        releaseStatus.set(ReleaseStatus.DRAFT)
        resolutionStrategy.set(ResolutionStrategy.AUTO)
    }
}

private fun Project.variable(name: String): String = providers.environmentVariable(name).getOrElse("")

private fun Project.existingFile(variable: String, path: String) =
    file(path).also { if (!it.isFile) throw GradleException("$variable names no file") }
