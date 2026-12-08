import com.stridelikeaboss.buildlogic.libs
import com.stridelikeaboss.buildlogic.version
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure
import org.jlleitschuh.gradle.ktlint.KtlintExtension

/** ktlint at the pinned version, failing the build on any violation. Rules: mobile/android/.editorconfig. */
class KtlintConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        with(target) {
            pluginManager.apply("org.jlleitschuh.gradle.ktlint")
            extensions.configure<KtlintExtension> {
                version.set(libs.version("ktlint"))
                android.set(true)
                ignoreFailures.set(false)
                filter {
                    exclude { it.file.invariantSeparatorsPath.contains("/build/") }
                }
            }
        }
    }
}
