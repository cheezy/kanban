plugins {
    id("stride.android.library")
    id("stride.android.compose")
}

android {
    namespace = "com.stridelikeaboss.core.designsystem"
    testFixtures {
        enable = true
    }
}

// The test fixtures hold StrideRoborazzi, the shared screenshot options. The
// Compose compiler runs on them too, so they need the Compose runtime.
dependencies {
    testFixturesImplementation(platform(libs.androidx.compose.bom))
    testFixturesImplementation(libs.androidx.compose.ui)
    testFixturesImplementation(libs.roborazzi)
}
