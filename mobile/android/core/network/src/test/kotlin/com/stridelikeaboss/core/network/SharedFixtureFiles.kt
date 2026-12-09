package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import java.io.File
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject

/** The shared fixtures folder, which core:network's build hands its tests. */
internal object SharedFixtureFiles {
    val names: List<String>
        get() {
            val folder = System.getProperty("stride.fixturesDir") ?: error("stride.fixturesDir is not set")
            return File(folder)
                .listFiles { file -> file.extension == "json" }
                .orEmpty()
                .map { it.nameWithoutExtension }
                .sorted()
        }

    /** [operationId]'s fixture with the first item of its `data` list (or `data.items`) changed. */
    fun changingFirstItem(operationId: String, change: MutableMap<String, JsonElement>.() -> Unit): String {
        val body = SharedFixtures.json.parseToJsonElement(SharedFixtures.body(operationId)).jsonObject
        val data = body.getValue("data")
        val newData =
            if (data is JsonArray) {
                changeFirst(data, change)
            } else {
                val page = data.jsonObject.toMutableMap()
                page["items"] = changeFirst(page.getValue("items").jsonArray, change)
                JsonObject(page)
            }
        return JsonObject(body + ("data" to newData)).toString()
    }

    /**
     * The JSON with null keys left out and every date written as its instant:
     * the generated types read a null and a missing key as the same null, and
     * write a date in their own form.
     */
    fun normalised(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.filterValues { it != JsonNull }.mapValues { normalised(it.value) })
        is JsonArray -> JsonArray(value.map(::normalised))
        is JsonPrimitive -> instant(value) ?: value
    }

    private fun changeFirst(items: JsonArray, change: MutableMap<String, JsonElement>.() -> Unit): JsonArray {
        val first = items.first().jsonObject.toMutableMap().apply(change)
        return JsonArray(listOf(JsonObject(first)) + items.drop(1))
    }

    private fun instant(value: JsonPrimitive): JsonPrimitive? {
        if (!value.isString) return null
        return try {
            JsonPrimitive(OffsetDateTime.parse(value.content).toInstant().toString())
        } catch (_: DateTimeParseException) {
            null
        }
    }
}
