import java.net.URI

plugins {
    id("stride.android.application")
    id("stride.android.compose")
    id("stride.android.hilt")
}

/**
 * The debug server URL check, run in the build rather than at the app's first
 * sign-in. It parses with java.net.URI and applies ServerConfig.parse's rules
 * rather than a regex of its own: https with no port, or http to a local host
 * with a port from 1 to 65535; no user, path, query or fragment. The local
 * hosts are a copy of ServerConfig.LOCAL_HOSTS and the debug cleartext domains,
 * and android_project_test.exs fails when the three differ. URI refuses a quote
 * or a backslash, so none reaches the Java literal.
 */
fun isServerUrl(url: String): Boolean {
    val localHosts = setOf("localhost", "127.0.0.1", "10.0.2.2")
    val uri = runCatching { URI(url) }.getOrNull() ?: return false
    val authority = uri.rawAuthority ?: return false
    val plain = uri.host != null && !authority.contains('@') && uri.rawQuery == null && uri.rawFragment == null &&
        (uri.rawPath.isNullOrEmpty() || uri.rawPath == "/")
    return plain &&
        when (uri.scheme) {
            "https" -> uri.port == -1
            "http" -> uri.host in localHosts && (uri.port == -1 || uri.port in 1..65535)
            else -> false
        }
}

android {
    namespace = "com.stridelikeaboss.app"

    defaultConfig {
        // The OAuth redirect scheme in lib/kanban/devices/clients.ex is this
        // id, so no build type adds a suffix to it.
        applicationId = "com.stridelikeaboss.app"
        // An upload to Google Play takes the next code after the highest on any
        // of its tracks (StrideRelease.kt), or this one when it is higher.
        versionCode = 2
        versionName = "1.0.0"
    }

    buildFeatures {
        buildConfig = true
    }

    // The server the app signs in to. A release build always uses the hosted
    // server; a debug build uses a local one by default (10.0.2.2 is the Mac
    // from the emulator) or the one -Pstride.serverUrl names. docs/android-sign-in.md
    // says which OAuth redirect each pair sends.
    buildTypes {
        debug {
            val serverUrl = providers.gradleProperty("stride.serverUrl").getOrElse("http://10.0.2.2:4000")
            require(isServerUrl(serverUrl)) {
                "stride.serverUrl must be https://host, or http://localhost, 127.0.0.1 or 10.0.2.2 with a port " +
                    "from 1 to 65535: $serverUrl"
            }
            buildConfigField("String", "STRIDE_SERVER_URL", "\"$serverUrl\"")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            buildConfigField("String", "STRIDE_SERVER_URL", "\"https://www.stridelikeaboss.com\"")
        }
    }
}

dependencies {
    implementation(project(":core:network"))
    implementation(project(":core:auth"))
    implementation(project(":core:data"))
    implementation(project(":core:designsystem"))
    implementation(project(":core:push"))
    implementation(project(":feature:now"))
    implementation(project(":feature:review"))
    implementation(project(":feature:boards"))
    implementation(project(":feature:agents"))
    implementation(project(":feature:capture"))
    implementation(project(":feature:settings"))
    implementation(project(":widget"))
    implementation(libs.androidx.activity.compose)
    // Now's Open on the web opens its page in a Custom Tab.
    implementation(libs.androidx.browser)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.navigation3.ui)
    implementation(libs.androidx.compose.material3.adaptive.navigation.suite)
    // The widget's repeating work; the application gives WorkManager its configuration on demand.
    implementation(libs.androidx.work.runtime)

    testImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
    testImplementation(libs.okhttp.mockwebserver)

    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.compose.ui.test.junit4.accessibility)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    // The audit's text checks, without the fixtures' Robolectric and Roborazzi.
    androidTestImplementation(testFixtures(project(":core:designsystem"))) {
        (this as ModuleDependency).isTransitive = false
    }
}
