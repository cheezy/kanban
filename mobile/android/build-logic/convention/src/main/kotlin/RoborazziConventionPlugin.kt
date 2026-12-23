import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.dsl.LibraryExtension
import com.stridelikeaboss.buildlogic.StrideAndroid
import com.stridelikeaboss.buildlogic.library
import com.stridelikeaboss.buildlogic.libs
import io.github.takahirom.roborazzi.RoborazziExtension
import org.gradle.api.GradleException
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.api.tasks.testing.Test
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.dependencies
import org.gradle.kotlin.dsl.withType

/**
 * Roborazzi screenshot tests on Robolectric. The references are recorded on a
 * Mac into the committed src/test/screenshots folder, and every test compares
 * with the shared tolerances in StrideAndroid, read through
 * StrideRoborazzi.options in core:designsystem's test fixtures.
 */
class RoborazziConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            val threshold = StrideAndroid.ROBORAZZI_CHANGE_THRESHOLD
            if (threshold !in 0f..StrideAndroid.ROBORAZZI_MAX_CHANGE_THRESHOLD) {
                throw GradleException("The Roborazzi tolerance must be between 0 and 1%, not $threshold.")
            }
            val distance = StrideAndroid.ROBORAZZI_COLOR_DISTANCE
            if (distance !in 0f..StrideAndroid.ROBORAZZI_MAX_COLOR_DISTANCE) {
                throw GradleException(
                    "The Roborazzi colour distance must be between 0 and " +
                        "${StrideAndroid.ROBORAZZI_MAX_COLOR_DISTANCE}, not $distance."
                )
            }

            pluginManager.apply("io.github.takahirom.roborazzi")
            extensions.configure<RoborazziExtension> {
                outputDir.set(layout.projectDirectory.dir("src/test/screenshots"))
            }
            pluginManager.withPlugin("com.android.application") {
                extensions.configure<ApplicationExtension> { testOptions.unitTests.isIncludeAndroidResources = true }
            }
            pluginManager.withPlugin("com.android.library") {
                extensions.configure<LibraryExtension> { testOptions.unitTests.isIncludeAndroidResources = true }
            }
            tasks.withType<Test>().configureEach {
                maxHeapSize = StrideAndroid.SCREENSHOT_TEST_HEAP
                systemProperty(StrideAndroid.ROBORAZZI_THRESHOLD_PROPERTY, threshold.toString())
                systemProperty(StrideAndroid.ROBORAZZI_COLOR_DISTANCE_PROPERTY, distance.toString())
                // Robolectric sets the language from a test's qualifiers but keeps the machine's time zone.
                systemProperty("user.timezone", "UTC")
            }
            dependencies {
                add("testImplementation", libs.library("junit"))
                add("testImplementation", libs.library("robolectric"))
                add("testImplementation", libs.library("roborazzi"))
                add("testImplementation", libs.library("roborazzi-compose"))
                add("testImplementation", libs.library("roborazzi-junit-rule"))
                add("testImplementation", libs.library("androidx-compose-ui-test-junit4"))
                add("testImplementation", libs.library("androidx-test-core"))
                add("testImplementation", libs.library("androidx-test-ext-junit"))
                add("debugImplementation", libs.library("androidx-compose-ui-test-manifest"))
                if (path != ":core:designsystem") {
                    add("testImplementation", testFixtures(project(":core:designsystem")))
                }
            }
        }
    }
}
