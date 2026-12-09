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

tasks.withType<Test>().configureEach {
    jvmArgumentProviders.add(
        SharedTokensArgument(layout.projectDirectory.file("../../../shared/tokens/tokens.json").asFile)
    )
}

// The test fixtures hold StrideRoborazzi, the shared screenshot options. The
// Compose compiler runs on them too, so they need the Compose runtime.
dependencies {
    testFixturesImplementation(platform(libs.androidx.compose.bom))
    testFixturesImplementation(libs.androidx.compose.ui)
    testFixturesImplementation(libs.roborazzi)
}
