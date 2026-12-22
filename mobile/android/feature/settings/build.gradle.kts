plugins {
    id("stride.android.library")
    id("stride.android.compose")
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.feature.settings"
}

dependencies {
    implementation(project(":core:data"))
    implementation(project(":core:designsystem"))
    implementation(project(":core:push"))
    // The prompt asks for the notification permission through an activity result.
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.viewmodel)
    implementation(libs.androidx.lifecycle.runtime.compose)

    testImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
}
