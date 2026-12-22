package com.stridelikeaboss.buildlogic

import com.android.build.api.dsl.ApplicationExtension
import org.gradle.api.GradleException
import org.gradle.api.Project

/** A Firebase project's values, as its console shows them for an Android app; all empty when a build is given none. */
private class FirebaseValues(val projectId: String, val appId: String, val apiKey: String, val senderId: String) {
    val all: List<String> get() = listOf(projectId, appId, apiKey, senderId)
}

/**
 * Gives each build type its own Firebase project as BuildConfig fields, from
 * `stride.firebase.<type>.*` Gradle properties or `STRIDE_FIREBASE_<TYPE>_*`
 * variables, never from a file in the repository. A build type with none is
 * built without pushes; the two may not name one project, so a test push from
 * a debug build's project never reaches the app from Google Play.
 */
internal fun ApplicationExtension.configureStrideFirebase(project: Project) {
    val debug = project.firebaseValues("debug")
    val release = project.firebaseValues("release")
    if (debug.projectId.isNotEmpty() && debug.projectId == release.projectId) {
        throw GradleException("stride.firebase.debug.projectId and stride.firebase.release.projectId must differ")
    }
    if (debug.senderId.isNotEmpty() && debug.senderId == release.senderId) {
        throw GradleException("stride.firebase.debug.senderId and stride.firebase.release.senderId must differ")
    }
    mapOf("debug" to debug, "release" to release).forEach { (name, values) ->
        buildTypes.getByName(name) {
            buildConfigField("String", "STRIDE_FIREBASE_PROJECT_ID", "\"${values.projectId}\"")
            buildConfigField("String", "STRIDE_FIREBASE_APP_ID", "\"${values.appId}\"")
            buildConfigField("String", "STRIDE_FIREBASE_API_KEY", "\"${values.apiKey}\"")
            buildConfigField("String", "STRIDE_FIREBASE_SENDER_ID", "\"${values.senderId}\"")
        }
    }
}

/** The build type's values, whole or empty; a refusal names the property and never what it holds. */
private fun Project.firebaseValues(buildType: String): FirebaseValues {
    val values = FirebaseValues(
        projectId = firebaseValue(buildType, "projectId", Regex("[a-z][a-z0-9-]{4,28}[a-z0-9]")),
        appId = firebaseValue(buildType, "appId", Regex("1:[0-9]+:android:[0-9a-f]+")),
        apiKey = firebaseValue(buildType, "apiKey", Regex("[A-Za-z0-9_-]+")),
        senderId = firebaseValue(buildType, "senderId", Regex("[0-9]+"))
    )
    if (values.all.any(String::isEmpty) && values.all.any(String::isNotEmpty)) {
        throw GradleException(
            "Set all four of stride.firebase.$buildType.projectId, appId, apiKey and senderId, or none of them"
        )
    }
    if (values.appId.isNotEmpty() && values.appId.split(":")[1] != values.senderId) {
        throw GradleException("stride.firebase.$buildType.appId and senderId must be of one Firebase project")
    }
    return values
}

private fun Project.firebaseValue(buildType: String, name: String, shape: Regex): String {
    val property = "stride.firebase.$buildType.$name"
    val variable = property.replace(Regex("([a-z])([A-Z])"), "$1_$2").replace('.', '_').uppercase()
    val value = providers.gradleProperty(property).orElse(providers.environmentVariable(variable)).getOrElse("")
    if (value.isNotEmpty() && !shape.matches(value)) {
        throw GradleException("$property (or $variable) is not of the shape Firebase gives it")
    }
    return value
}
