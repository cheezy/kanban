import com.android.build.api.dsl.LibraryExtension
import com.stridelikeaboss.buildlogic.configureStrideAndroid
import com.stridelikeaboss.buildlogic.enforceCoreOnlyDependencies
import com.stridelikeaboss.buildlogic.isCoreOnlyModule
import com.stridelikeaboss.buildlogic.library
import com.stridelikeaboss.buildlogic.libs
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.dependencies

/**
 * Every library module (core, feature and widget): AGP's library plugin with
 * Kotlin built in, the SDK levels, the JDK, ktlint and JUnit for plain JVM
 * tests. Feature modules and the widget may depend only on core modules.
 */
class AndroidLibraryConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            pluginManager.apply("com.android.library")
            pluginManager.apply("stride.ktlint")
            extensions.configure<LibraryExtension> { configureStrideAndroid() }
            if (isCoreOnlyModule()) enforceCoreOnlyDependencies()
            dependencies { add("testImplementation", libs.library("junit")) }
        }
    }
}
