import com.android.build.api.variant.DeviceTestBuilder

plugins {
    id("stride.android.library")
}

android {
    namespace = "com.stridelikeaboss.core.auth"
}

// ApprovalSignerTest signs the shared approval challenge, read from the file
// itself so a changed fixture reruns the test. The path is a relative input,
// so the test's cache key does not depend on where the repository is.
class ApprovalChallengeFixtureArgument(
    @get:InputFile
    @get:PathSensitive(PathSensitivity.RELATIVE)
    val file: File
) : CommandLineArgumentProvider {
    override fun asArguments(): List<String> = listOf("-Dstride.approvalChallengeFixture=${file.path}")
}

// ApprovalKeyTest reads the same file from its test APK's assets on the emulator.
androidComponents {
    onVariants(selector().withBuildType("debug")) { variant ->
        variant.deviceTests[DeviceTestBuilder.ANDROID_TEST_TYPE]?.sources?.assets
            ?.addStaticSourceDirectory(layout.projectDirectory.dir("../../../shared/fixtures").asFile.path)
    }
}

tasks.withType<Test>().configureEach {
    jvmArgumentProviders.add(
        ApprovalChallengeFixtureArgument(
            layout.projectDirectory.file("../../../shared/fixtures/createMyReviewApprovalChallenge.json").asFile
        )
    )
}

dependencies {
    implementation(libs.kotlinx.coroutines.core)
    implementation(libs.androidx.datastore)
    // The sign-in: AppAuth picks the browser that opens the authorize page,
    // in a Custom Tab where the browser offers one.
    implementation(libs.appauth)
    implementation(libs.androidx.browser)
    // BiometricPromptUnlocker takes the app's FragmentActivity, so the
    // biometric library (and the fragment library under it) is API.
    api(libs.androidx.biometric)

    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.ext.junit)

    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.kotlinx.coroutines.test)
}
