plugins {
    id("stride.android.library")
    id("stride.android.room")
}

android {
    namespace = "com.stridelikeaboss.core.data"
}

dependencies {
    // The cache keys name core:network's generated models, CacheCleanup is a
    // SessionCleanup and CacheWipingSignInStore a SignInStore, so core:network
    // (with core:auth) is part of this module's API.
    api(project(":core:network"))

    // TaskActionRepositoryTest runs the moves, replies and attempts through
    // the real client against a local server.
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.androidx.test.ext.junit)
}
