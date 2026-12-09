plugins {
    id("stride.android.library")
    id("stride.android.openapi")
}

android {
    namespace = "com.stridelikeaboss.core.network"
}

// The shared example responses. Debug builds carry them as Java resources for
// FixtureStrideApi (src/debug), so previews and tests in any module read them;
// release builds carry neither the fixtures nor the fake.
val sharedFixtures = layout.projectDirectory.dir("../../../shared/fixtures")

androidComponents {
    onVariants(selector().withBuildType("debug")) { variant ->
        variant.sources.resources?.addStaticSourceDirectory(sharedFixtures.asFile.path)
    }
}

// FixtureDecodingTest checks every file in the folder, not only the ones a
// test names, so it reads the folder itself. The folder is a relative input,
// so the test's cache key does not depend on where the repository is.
class SharedFixturesArgument(
    @get:InputDirectory
    @get:PathSensitive(PathSensitivity.RELATIVE)
    val dir: File
) : CommandLineArgumentProvider {
    override fun asArguments(): List<String> = listOf("-Dstride.fixturesDir=${dir.path}")
}

tasks.withType<Test>().configureEach {
    jvmArgumentProviders.add(SharedFixturesArgument(sharedFixtures.asFile))
}

dependencies {
    testImplementation(libs.kotlinx.coroutines.test)
}
