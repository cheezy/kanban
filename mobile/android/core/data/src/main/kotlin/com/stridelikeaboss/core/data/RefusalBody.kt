package com.stridelikeaboss.core.data

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The text of [field] in a refusal's JSON [body], or null when the body has none or is not JSON. */
internal fun refusalField(body: String?, field: String): String? =
    (refusalValue(body, field) as? JsonPrimitive)?.content

/** How many entries the list [field] of a refusal's JSON [body] holds, or null when it holds no list. */
internal fun refusalCount(body: String?, field: String): Int? = (refusalValue(body, field) as? JsonArray)?.size

/** The first message under `errors.<field>` in a validation refusal's JSON [body], or null when it has none. */
internal fun refusalFieldError(body: String?, field: String): String? {
    val errors = refusalValue(body, "errors") as? JsonObject ?: return null
    val messages = errors[field] as? JsonArray ?: return null
    return messages.firstNotNullOfOrNull { message -> (message as? JsonPrimitive)?.takeIf { it.isString }?.content }
}

private fun refusalValue(body: String?, field: String): JsonElement? {
    val text = body ?: return null
    return try {
        (Json.parseToJsonElement(text) as? JsonObject)?.get(field)
    } catch (_: SerializationException) {
        null
    }
}
