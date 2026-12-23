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

// DesignTokenTest holds the generated DesignTokens.kt to the shared tokens, so
// the file is an input of the tests: a change to it alone runs them again. It
// is a relative input, so the cache key does not depend on where the
// repository is.
class SharedTokensArgument(
    @get:InputFile
    @get:PathSensitive(PathSensitivity.RELATIVE)
    val file: File
) : CommandLineArgumentProvider {
    override fun asArguments(): List<String> = listOf("-Dstride.tokensFile=${file.path}")
}

// LocalizationTest holds the generated strings.xml files to the shared strings
// of every locale, so it reads the folder, a relative input as the tokens file
// is. The strings.xml files are the module's own resources, already an input.
class SharedStringsArgument(
    @get:InputDirectory
    @get:PathSensitive(PathSensitivity.RELATIVE)
    val dir: File
) : CommandLineArgumentProvider {
    override fun asArguments(): List<String> = listOf("-Dstride.stringsDir=${dir.path}")
}

tasks.withType<Test>().configureEach {
    jvmArgumentProviders.add(
        SharedTokensArgument(layout.projectDirectory.file("../../../shared/tokens/tokens.json").asFile)
    )
    jvmArgumentProviders.add(
        SharedStringsArgument(layout.projectDirectory.dir("../../../shared/strings").asFile)
    )
}

dependencies {
    implementation(libs.androidx.compose.material3.adaptive.layout)

    // The test fixtures hold StrideRoborazzi, the shared screenshot options, and
    // clearSheetFocus. The Compose compiler runs on them too, so they need the
    // Compose runtime.
    testFixturesImplementation(platform(libs.androidx.compose.bom))
    testFixturesImplementation(libs.androidx.compose.ui)
    testFixturesImplementation(libs.androidx.compose.ui.test.junit4)
    testFixturesImplementation(libs.robolectric)
    testFixturesImplementation(libs.roborazzi)
    // The shared components' tests run the Accessibility Test Framework checks.
    testImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
}
