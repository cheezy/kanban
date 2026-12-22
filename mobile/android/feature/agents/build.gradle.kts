plugins {
    id("stride.android.library")
    id("stride.android.compose")
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.feature.agents"
}

dependencies {
    implementation(project(":core:data"))
    implementation(project(":core:designsystem"))
    implementation(libs.androidx.lifecycle.viewmodel)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.compose.material3.adaptive.layout)

    testImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
}
