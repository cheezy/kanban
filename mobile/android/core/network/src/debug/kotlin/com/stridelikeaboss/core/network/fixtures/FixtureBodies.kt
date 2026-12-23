package com.stridelikeaboss.core.network.fixtures

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject

/** Bodies the shared fixtures lack, made from them, for [FixtureStrideApi]'s `replacing`. */
public object FixtureBodies {
    /** `getMe` for a person whose plan does not include the app. */
    public fun lockedMe(): String {
        val me = Json.parseToJsonElement(SharedFixtures.body("getMe")).jsonObject
        val data = JsonObject(me.getValue("data").jsonObject + ("app_unlocked" to JsonPrimitive(false)))
        return JsonObject(me + ("data" to data)).toString()
    }

    /**
     * The review and its queue row as a large change: one this device may
     * approve, as the server answers a tablet, or may not, as it answers a phone.
     */
    public fun largeReview(approvable: Boolean = true): Map<String, String> = mapOf(
        "getMyReview" to replaced("getMyReview") { data ->
            val verdict = if (approvable) APPROVABLE else TOO_LARGE
            JsonObject(data.jsonObject + ("files" to largeFiles()) + ("size" to LARGE_SIZE) + verdict)
        },
        "listMyReviews" to replaced("listMyReviews") { data ->
            val rows = data.jsonArray
            JsonArray(listOf(largeRow(rows.first().jsonObject, approvable)) + rows.drop(1))
        }
    )

    private fun largeRow(row: JsonObject, approvable: Boolean): JsonObject {
        val details = JsonObject(row.getValue("details").jsonObject + ("size" to LARGE_SIZE))
        val actions = row.getValue("actions").jsonArray.filter { action -> approvable || action != APPROVE }
        return JsonObject(row + ("details" to details) + ("actions" to JsonArray(actions)))
    }

    private fun largeFiles(): JsonArray = JsonArray(
        List(LARGE_FILES) { index ->
            JsonObject(
                mapOf(
                    "index" to JsonPrimitive(index),
                    "path" to JsonPrimitive("lib/example/part_${index + 1}.ex"),
                    "additions" to JsonPrimitive(LARGE_LINES / LARGE_FILES),
                    "deletions" to JsonPrimitive(0),
                    "truncated" to JsonPrimitive(false),
                    "flagged" to JsonPrimitive(false),
                    "flag_reason" to JsonNull
                )
            )
        }
    )

    private fun replaced(operationId: String, change: (JsonElement) -> JsonElement): String {
        val body = Json.parseToJsonElement(SharedFixtures.body(operationId)).jsonObject
        return JsonObject(body + ("data" to change(body.getValue("data")))).toString()
    }

    private const val LARGE_FILES = 14
    private const val LARGE_LINES = 644
    private val LARGE_SIZE = JsonObject(
        mapOf(
            "files" to JsonPrimitive(LARGE_FILES),
            "files_unknown" to JsonPrimitive(false),
            "changed_lines" to JsonPrimitive(LARGE_LINES),
            "truncated" to JsonPrimitive(false),
            "large_change" to JsonPrimitive(true)
        )
    )
    private val APPROVE = JsonPrimitive("approve")
    private val APPROVABLE = mapOf("approvable_here" to JsonPrimitive(true), "approvable_here_reason" to JsonNull)
    private val TOO_LARGE = mapOf(
        "approvable_here" to JsonPrimitive(false),
        "approvable_here_reason" to JsonPrimitive("too_large_for_phone")
    )
}
