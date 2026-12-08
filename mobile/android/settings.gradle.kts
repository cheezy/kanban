pluginManagement {
    includeBuild("build-logic")
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
    }
}

rootProject.name = "Stride"

// The 13 modules of the Phase 1 design (docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md).
// Feature modules and the widget depend only on core modules; the library
// convention plugin fails the build when one depends on anything else.
include(":app")
include(":core:network")
include(":core:auth")
include(":core:data")
include(":core:designsystem")
include(":core:push")
include(":feature:now")
include(":feature:review")
include(":feature:boards")
include(":feature:agents")
include(":feature:capture")
include(":feature:settings")
include(":widget")
