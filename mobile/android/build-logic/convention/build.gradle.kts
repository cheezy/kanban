plugins {
    `kotlin-dsl`
    alias(libs.plugins.ktlint)
}

group = "com.stridelikeaboss.buildlogic"

// The JDK every Android module compiles for is pinned in StrideAndroid.kt;
// build-logic itself compiles for the same version.
java {
    toolchain.languageVersion.set(JavaLanguageVersion.of(17))
}

// The plugins the conventions apply. Their versions come only from the
// catalog, so no module build file names a plugin version.
dependencies {
    implementation(libs.android.gradlePlugin)
    implementation(libs.kotlin.gradlePlugin)
    implementation(libs.compose.gradlePlugin)
    implementation(libs.ksp.gradlePlugin)
    implementation(libs.hilt.gradlePlugin)
    implementation(libs.roborazzi.gradlePlugin)
    implementation(libs.ktlint.gradlePlugin)
    implementation(libs.openapi.generator.gradlePlugin)
    implementation(libs.kotlin.serialization.gradlePlugin)
    implementation(libs.room.gradlePlugin)
    implementation(libs.play.publisher.gradlePlugin)
    implementation(libs.play.publisher.android)
}

ktlint {
    version.set(libs.versions.ktlint)
}

gradlePlugin {
    plugins {
        register("androidApplication") {
            id = "stride.android.application"
            implementationClass = "AndroidApplicationConventionPlugin"
        }
        register("androidLibrary") {
            id = "stride.android.library"
            implementationClass = "AndroidLibraryConventionPlugin"
        }
        register("androidCompose") {
            id = "stride.android.compose"
            implementationClass = "AndroidComposeConventionPlugin"
        }
        register("androidHilt") {
            id = "stride.android.hilt"
            implementationClass = "HiltConventionPlugin"
        }
        register("androidRoborazzi") {
            id = "stride.android.roborazzi"
            implementationClass = "RoborazziConventionPlugin"
        }
        register("androidOpenApi") {
            id = "stride.android.openapi"
            implementationClass = "AndroidOpenApiConventionPlugin"
        }
        register("androidRoom") {
            id = "stride.android.room"
            implementationClass = "RoomConventionPlugin"
        }
        register("ktlint") {
            id = "stride.ktlint"
            implementationClass = "KtlintConventionPlugin"
        }
    }
}
