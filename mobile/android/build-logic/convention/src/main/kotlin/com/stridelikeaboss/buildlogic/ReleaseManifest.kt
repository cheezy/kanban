package com.stridelikeaboss.buildlogic

import com.android.build.api.artifact.SingleArtifact
import com.android.build.api.variant.ApplicationAndroidComponentsExtension
import org.gradle.api.Project
import org.gradle.api.file.Directory
import org.gradle.api.file.RegularFile
import org.gradle.api.provider.Provider
import org.gradle.api.tasks.InputDirectory
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.testing.Test
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.withType
import org.gradle.process.CommandLineArgumentProvider

/** The system property that names the merged release manifest to the app's JVM tests. */
internal const val RELEASE_MANIFEST_PROPERTY = "stride.releaseManifest"

/** The system property that names the main source set's resources to them. */
internal const val MAIN_RESOURCES_PROPERTY = "stride.mainResources"

/**
 * Hands the app's merged release manifest and its main resources, some of
 * which the debug build replaces, to its JVM tests, so
 * `testDebugUnitTest`, which the hook and CI run, also checks what a release
 * build registers (W2966: no custom URL scheme). No other check before a
 * release reads the release variant.
 */
internal fun Project.passReleaseManifestToUnitTests() {
    val manifest = objects.fileProperty()
    extensions.configure<ApplicationAndroidComponentsExtension> {
        onVariants(selector().withBuildType("release")) { variant ->
            manifest.set(variant.artifacts.get(SingleArtifact.MERGED_MANIFEST))
        }
    }
    tasks.withType<Test>().configureEach {
        jvmArgumentProviders.add(ReleaseManifestArgument(manifest, layout.projectDirectory.dir("src/main/res")))
    }
}

internal class ReleaseManifestArgument(
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    val manifest: Provider<RegularFile>,
    @get:InputDirectory
    @get:PathSensitive(PathSensitivity.RELATIVE)
    val resources: Directory
) : CommandLineArgumentProvider {
    override fun asArguments(): Iterable<String> = listOf(
        "-D$RELEASE_MANIFEST_PROPERTY=${manifest.get().asFile.absolutePath}",
        "-D$MAIN_RESOURCES_PROPERTY=${resources.asFile.absolutePath}"
    )
}
