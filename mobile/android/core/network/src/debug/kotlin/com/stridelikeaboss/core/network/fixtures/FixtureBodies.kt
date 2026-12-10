package com.stridelikeaboss.core.network.fixtures

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject

/** Bodies the shared fixtures lack, made from them, for [FixtureStrideApi]'s `replacing`. */
public object FixtureBodies {
    /** `getMe` for a person whose plan does not include the app. */
    public fun lockedMe(): String {
        val me = Json.parseToJsonElement(SharedFixtures.body("getMe")).jsonObject
        val data = JsonObject(me.getValue("data").jsonObject + ("app_unlocked" to JsonPrimitive(false)))
        return JsonObject(me + ("data" to data)).toString()
    }
}
