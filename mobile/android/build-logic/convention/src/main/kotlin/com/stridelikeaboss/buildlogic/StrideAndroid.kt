package com.stridelikeaboss.buildlogic

import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.dsl.LibraryExtension
import com.android.build.api.dsl.Lint
import org.gradle.api.GradleException
import org.gradle.api.JavaVersion
import org.gradle.api.Project
import org.gradle.api.artifacts.MinimalExternalModuleDependency
import org.gradle.api.artifacts.ProjectDependency
import org.gradle.api.artifacts.VersionCatalog
import org.gradle.api.artifacts.VersionCatalogsExtension
import org.gradle.kotlin.dsl.getByType

/** The SDK levels and JDK every module builds with (decision C1). */
object StrideAndroid {
    const val MIN_SDK = 28
    const val COMPILE_SDK = 37

    /**
     * Compose 1.13 from the pinned BOM must compile against Android 37.1 or
     * later, so the app compiles against 37.2, the latest stable minor release
     * of API 37. The target stays API 37.
     */
    const val COMPILE_SDK_MINOR = 2
    const val TARGET_SDK = 37
    val JDK: JavaVersion = JavaVersion.VERSION_17

    /** The runner every module's instrumented tests (`src/androidTest`) run under. */
    const val TEST_INSTRUMENTATION_RUNNER = "androidx.test.runner.AndroidJUnitRunner"

    /**
     * The one Roborazzi comparison tolerance, the share of pixels a screenshot
     * may differ from its reference (decision C4). It is the smallest value
     * that lets images recorded on a Mac pass on CI's Linux runner, and never
     * more than 1%. No test sets its own.
     */
    const val ROBORAZZI_CHANGE_THRESHOLD = 0f

    /** The largest tolerance decision C4 allows. */
    const val ROBORAZZI_MAX_CHANGE_THRESHOLD = 0.01f

    /** The system property the Roborazzi convention hands the tolerance to tests through. */
    const val ROBORAZZI_THRESHOLD_PROPERTY = "stride.roborazzi.changeThreshold"

    /**
     * How far a pixel's colour may move before Roborazzi counts it as changed,
     * in differ's RGBA distance. Skia on CI's Linux runner rounds anti-aliased
     * edges up to 2 levels in 255 from this Mac's, 0.0136 (run 48808918036);
     * no token, layout or text change moves a pixel this little.
     */
    const val ROBORAZZI_COLOR_DISTANCE = 0.02f

    /** The largest colour distance the convention allows: 5 levels in 255 on one channel. */
    const val ROBORAZZI_MAX_COLOR_DISTANCE = 0.02f

    /** The system property the Roborazzi convention hands the colour distance to tests through. */
    const val ROBORAZZI_COLOR_DISTANCE_PROPERTY = "stride.roborazzi.colorDistance"

    /**
     * The heap of a module's screenshot tests, which share one test process.
     * Drawing the difference of `:feature:review`'s tallest image takes more
     * than 1.5 GB, and a failure without it says nothing of what changed.
     */
    const val SCREENSHOT_TEST_HEAP = "3g"
}

internal val Project.libs: VersionCatalog
    get() = extensions.getByType<VersionCatalogsExtension>().named("libs")

internal fun VersionCatalog.library(alias: String): MinimalExternalModuleDependency = findLibrary(alias).get().get()

internal fun VersionCatalog.version(alias: String): String = findVersion(alias).get().requiredVersion

// Versions are pinned on purpose, so lint's "newer version available" checks
// would only report the pins.
private fun Lint.configureStrideLint() {
    abortOnError = true
    checkDependencies = true
    disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion")
}

internal fun ApplicationExtension.configureStrideAndroid() {
    compileSdk = StrideAndroid.COMPILE_SDK
    compileSdkMinor = StrideAndroid.COMPILE_SDK_MINOR
    defaultConfig {
        minSdk = StrideAndroid.MIN_SDK
        targetSdk = StrideAndroid.TARGET_SDK
        testInstrumentationRunner = StrideAndroid.TEST_INSTRUMENTATION_RUNNER
    }
    compileOptions {
        sourceCompatibility = StrideAndroid.JDK
        targetCompatibility = StrideAndroid.JDK
    }
    lint { configureStrideLint() }
    // Emulator tests run with animations off, so an accessibility check never measures a moving control.
    testOptions { animationsDisabled = true }
}

internal fun LibraryExtension.configureStrideAndroid() {
    compileSdk = StrideAndroid.COMPILE_SDK
    compileSdkMinor = StrideAndroid.COMPILE_SDK_MINOR
    defaultConfig {
        minSdk = StrideAndroid.MIN_SDK
        testInstrumentationRunner = StrideAndroid.TEST_INSTRUMENTATION_RUNNER
    }
    compileOptions {
        sourceCompatibility = StrideAndroid.JDK
        targetCompatibility = StrideAndroid.JDK
    }
    lint {
        targetSdk = StrideAndroid.TARGET_SDK
        configureStrideLint()
    }
    testOptions {
        targetSdk = StrideAndroid.TARGET_SDK
        animationsDisabled = true
    }
}

/**
 * The JVM test libraries every module's tests share (design §19.3): JUnit,
 * coroutines' test dispatchers, and Turbine for flows.
 */
internal fun Project.addUnitTestLibraries() {
    listOf("junit", "kotlinx-coroutines-test", "turbine").forEach { alias ->
        dependencies.add("testImplementation", libs.library(alias))
    }
}

/** True for the modules that may depend on core modules only: the features and the widget. */
internal fun Project.isCoreOnlyModule(): Boolean = path.startsWith(":feature:") || path == ":widget"

/**
 * Fails the build when a feature module or the widget depends on a project
 * that is not a core module (design section 6: features know only core).
 * AGP's own test configurations depend on the module itself, which is allowed.
 */
internal fun Project.enforceCoreOnlyDependencies() {
    afterEvaluate {
        configurations.forEach { configuration ->
            configuration.dependencies.withType(ProjectDependency::class.java).forEach { dependency ->
                if (dependency.path != path && !dependency.path.startsWith(":core:")) {
                    throw GradleException(
                        "$path may depend only on :core: modules, but ${configuration.name} " +
                            "depends on ${dependency.path}."
                    )
                }
            }
        }
    }
}
