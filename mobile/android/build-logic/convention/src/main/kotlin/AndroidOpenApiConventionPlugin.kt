import com.android.build.api.variant.LibraryAndroidComponentsExtension
import com.stridelikeaboss.buildlogic.configureStrideClient
import com.stridelikeaboss.buildlogic.library
import com.stridelikeaboss.buildlogic.libs
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.dependencies
import org.gradle.kotlin.dsl.register
import org.openapitools.generator.gradle.plugin.tasks.GenerateTask

/**
 * The generated Stride API client (W2826). Each variant gets a task that runs
 * openapi-generator's `kotlin` generator (OkHttp and kotlinx.serialization) on
 * the module's `openapi.json`, which `mix mobile.api` derives from the
 * contract, into the build directory. Nothing it writes is committed.
 */
class AndroidOpenApiConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            pluginManager.apply("org.jetbrains.kotlin.plugin.serialization")
            val contract = layout.projectDirectory.file("openapi.json")
            // Waits for the library plugin, whose extension and `implementation`
            // configuration this needs, so the order a module applies them in does not matter.
            pluginManager.withPlugin("com.android.library") {
                extensions.configure<LibraryAndroidComponentsExtension> {
                    onVariants { variant ->
                        val name = variant.name.replaceFirstChar(Char::uppercaseChar)
                        val generate =
                            tasks.register<GenerateTask>("generate${name}StrideApiClient") {
                                configureStrideClient(contract)
                            }
                        variant.sources.kotlin?.addGeneratedSourceDirectory(generate, GenerateTask::outputDir)
                    }
                }
                dependencies {
                    add("implementation", libs.library("kotlinx-serialization-json"))
                    add("implementation", libs.library("okhttp"))
                }
            }
        }
    }
}
