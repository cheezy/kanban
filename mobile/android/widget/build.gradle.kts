plugins {
    id("stride.android.library")
    // Glance's composables need the Compose compiler, and its tests Roborazzi.
    id("stride.android.compose")
    // The widget reaches the app's graph through a Hilt entry point.
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.widget"
}

dependencies {
    // DecisionsWidgetSource, which the app builds, names both modules' types.
    api(project(":core:data"))
    api(project(":core:push"))
    implementation(project(":core:designsystem"))
    implementation(libs.androidx.glance.appwidget)
    implementation(libs.androidx.glance.material3)
    implementation(libs.androidx.work.runtime)

    testImplementation(libs.androidx.work.testing)
}
