plugins {
    id("stride.android.application")
    id("stride.android.compose")
    id("stride.android.hilt")
}

android {
    namespace = "com.stridelikeaboss.app"

    defaultConfig {
        // The OAuth redirect scheme in lib/kanban/devices/clients.ex is this
        // id, so no build type adds a suffix to it.
        applicationId = "com.stridelikeaboss.app"
        versionCode = 1
        versionName = "0.1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
}

dependencies {
    implementation(project(":core:network"))
    implementation(project(":core:auth"))
    implementation(project(":core:data"))
    implementation(project(":core:designsystem"))
    implementation(project(":core:push"))
    implementation(project(":feature:now"))
    implementation(project(":feature:review"))
    implementation(project(":feature:boards"))
    implementation(project(":feature:agents"))
    implementation(project(":feature:capture"))
    implementation(project(":feature:settings"))
    implementation(project(":widget"))
    implementation(libs.androidx.activity.compose)

    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
}
