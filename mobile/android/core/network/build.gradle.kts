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
    // ApiClient.create takes core:auth's SessionTokens, so core:auth is part of
    // this module's API; its writers need @SessionWriter's opt-in, which only
    // RefreshCoordinator gives.
    api(project(":core:auth"))
    // ApiClient.create takes a CoroutineDispatcher and AppUpdateState exposes
    // a StateFlow, so coroutines are part of this module's API.
    api(libs.kotlinx.coroutines.core)
    // strideJson is a kotlinx.serialization Json, and the generated models it
    // reads are @Serializable, so kotlinx.serialization is part of the API too.
    api(libs.kotlinx.serialization.json)
    // LiveChannel's socket. Only PhoenixSocket.kt names it, so it stays out of
    // the API; it brings OkHttp 4 and Gson, and the catalog's OkHttp 5 wins.
    implementation(libs.javaphoenixclient)
    testImplementation(libs.okhttp.mockwebserver)
}
