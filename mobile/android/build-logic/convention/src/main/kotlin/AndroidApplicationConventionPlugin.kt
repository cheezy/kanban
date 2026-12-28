import com.android.build.api.dsl.ApplicationExtension
import com.stridelikeaboss.buildlogic.addUnitTestLibraries
import com.stridelikeaboss.buildlogic.configureStrideAndroid
import com.stridelikeaboss.buildlogic.configureStrideFirebase
import com.stridelikeaboss.buildlogic.configureStrideRelease
import com.stridelikeaboss.buildlogic.passReleaseManifestToUnitTests
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure

/**
 * The app module: AGP's application plugin with Kotlin built in, the SDK
 * levels, the JDK, ktlint, the JVM test libraries, each build type's Firebase
 * values, and the release build's signing and upload. Its JVM tests also read
 * the merged release manifest.
 */
class AndroidApplicationConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            pluginManager.apply("com.android.application")
            pluginManager.apply("stride.ktlint")
            extensions.configure<ApplicationExtension> {
                configureStrideAndroid()
                configureStrideFirebase(target)
            }
            configureStrideRelease()
            addUnitTestLibraries()
            passReleaseManifestToUnitTests()
        }
    }
}
