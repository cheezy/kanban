package com.stridelikeaboss.buildlogic

import org.gradle.api.file.RegularFile
import org.openapitools.generator.gradle.plugin.tasks.GenerateTask

/** The package the generated client's APIs, models and infrastructure live in. */
private const val STRIDE_CLIENT_PACKAGE = "com.stridelikeaboss.core.network.generated"

/**
 * The generator options. Each one that is not a plain choice works around
 * something the generator does with the contract:
 *
 * - `enumUnknownDefaultCase` gives every enum an `unknown_default_open_api`
 *   case, so a status the server adds later decodes instead of failing.
 * - `AnyType` maps to `JsonElement`, and the empty `OAuthRevokeResponse`
 *   object to `JsonObject`: the generator would write `Any` for both, which
 *   kotlinx.serialization cannot decode.
 * - The empty `push_environment` value needs a name to be a Kotlin enum
 *   case, and the client ids read better as `stride_android` than as the
 *   generator's `strideMinusAndroid`.
 * - The decision `details` union has no discriminator, and the generator
 *   merges its members into one class with every property required, so it
 *   stays a `JsonObject` that the data layer reads by the decision's kind.
 *
 * No option stops the client writing an unset optional field as null, which
 * the server reads as a value: core:network's `StrideJson.kt` does that.
 */
internal fun GenerateTask.configureStrideClient(contract: RegularFile) {
    generatorName.set("kotlin")
    library.set("jvm-okhttp4")
    inputSpec.set(contract)
    packageName.set(STRIDE_CLIENT_PACKAGE)
    globalProperties.set(
        mapOf(
            "apiDocs" to "false",
            "modelDocs" to "false",
            "apiTests" to "false",
            "modelTests" to "false"
        )
    )
    configOptions.set(
        mapOf(
            "serializationLibrary" to "kotlinx_serialization",
            "dateLibrary" to "java8",
            "enumUnknownDefaultCase" to "true",
            "omitGradleWrapper" to "true",
            "sourceFolder" to "src/main/kotlin",
            // core:network compiles in explicit API mode, which refuses a declaration with no visibility.
            "explicitApi" to "true"
        )
    )
    openapiNormalizer.set(mapOf("SIMPLIFY_ONEOF_ANYOF" to "true"))
    typeMappings.set(mapOf("AnyType" to "JsonElement"))
    importMappings.set(mapOf("JsonElement" to "kotlinx.serialization.json.JsonElement"))
    enumNameMappings.set(mapOf("" to "empty", "stride-ios" to "stride_ios", "stride-android" to "stride_android"))
    schemaMappings.set(
        mapOf(
            "DecisionItem_details" to "kotlinx.serialization.json.JsonObject",
            "OAuthRevokeResponse" to "kotlinx.serialization.json.JsonObject"
        )
    )
    cleanupOutput.set(true)
}
