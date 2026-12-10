import com.android.build.api.dsl.LibraryExtension
import com.stridelikeaboss.buildlogic.addUnitTestLibraries
import com.stridelikeaboss.buildlogic.configureStrideAndroid
import com.stridelikeaboss.buildlogic.enforceCoreOnlyDependencies
import com.stridelikeaboss.buildlogic.isCoreOnlyModule
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure
import org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension

/**
 * Every library module (core, feature and widget): AGP's library plugin with
 * Kotlin built in, the SDK levels, the JDK, ktlint and the JVM test libraries.
 * Feature modules and the widget may depend only on core modules.
 *
 * Explicit API mode makes the compiler refuse a declaration another module could
 * see without a visibility modifier, members included, which `mix android.lessons`
 * cannot see: Kotlin's default is public, and W2827, W2966 and W2834 each spent a
 * review round on declarations left at it.
 */
class AndroidLibraryConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            pluginManager.apply("com.android.library")
            pluginManager.apply("stride.ktlint")
            extensions.configure<KotlinAndroidProjectExtension> { explicitApi() }
            extensions.configure<LibraryExtension> { configureStrideAndroid() }
            if (isCoreOnlyModule()) enforceCoreOnlyDependencies()
            addUnitTestLibraries()
        }
    }
}
