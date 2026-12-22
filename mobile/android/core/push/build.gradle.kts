plugins {
    id("stride.android.library")
    // The messaging service is built by Android, so Hilt injects it.
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.core.push"
    // The notification tests read core:designsystem's strings, in every locale.
    // Not a shared setting: it merges the tests' manifest, which a module with
    // AppAuth on its classpath can build only with a src/test manifest like this one's.
    testOptions.unitTests.isIncludeAndroidResources = true
}

dependencies {
    // PushCleanup is a SessionCleanup, and core:network brings core:auth's
    // SignInStore, so core:network is part of this module's API.
    api(project(":core:network"))
    // The notifications' words, icon and colour.
    implementation(project(":core:designsystem"))
    implementation(libs.androidx.datastore)
    implementation(libs.firebase.messaging)
    implementation(libs.kotlinx.coroutines.play.services)

    // PushRegistrationTest sends through the real client to a local server.
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.androidx.test.ext.junit)
}
