// Every module applies its plugins through the convention plugins in
// build-logic, which also pin their versions from gradle/libs.versions.toml.
plugins {
    id("stride.ktlint")
}

// CI's ktlintCheck lints the convention plugins in build-logic as well.
tasks.named("ktlintCheck") {
    dependsOn(gradle.includedBuild("build-logic").task(":convention:ktlintCheck"))
}
tasks.named("ktlintFormat") {
    dependsOn(gradle.includedBuild("build-logic").task(":convention:ktlintFormat"))
}
