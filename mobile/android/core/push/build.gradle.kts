plugins {
    id("stride.android.library")
    // The messaging service is built by Android, so Hilt injects it.
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.core.push"
}

dependencies {
    // PushCleanup is a SessionCleanup, and core:network brings core:auth's
    // SignInStore, so core:network is part of this module's API.
    api(project(":core:network"))
    implementation(libs.androidx.datastore)
    implementation(libs.firebase.messaging)
    implementation(libs.kotlinx.coroutines.play.services)

    // PushRegistrationTest sends through the real client to a local server.
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.androidx.test.ext.junit)
}
