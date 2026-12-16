package com.stridelikeaboss.core.data

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The text of [field] in a refusal's JSON [body], or null when the body has none or is not JSON. */
internal fun refusalField(body: String?, field: String): String? {
    val text = body ?: return null
    val value = try {
        (Json.parseToJsonElement(text) as? JsonObject)?.get(field) as? JsonPrimitive
    } catch (_: SerializationException) {
        null
    }
    return value?.content
}
