plugins {
    id("stride.android.library")
}

android {
    namespace = "com.stridelikeaboss.core.auth"
}

dependencies {
    implementation(libs.kotlinx.coroutines.core)
    implementation(libs.androidx.datastore)
    // The sign-in: AppAuth picks the browser that opens the authorize page,
    // in a Custom Tab where the browser offers one.
    implementation(libs.appauth)
    implementation(libs.androidx.browser)
    implementation(libs.androidx.biometric)

    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.ext.junit)

    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.kotlinx.coroutines.test)
}
