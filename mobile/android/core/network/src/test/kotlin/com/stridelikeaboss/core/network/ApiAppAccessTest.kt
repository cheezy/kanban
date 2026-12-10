package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureBodies
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

class ApiAppAccessTest {
    @Test
    fun `a plan that includes the app is unlocked`() = runTest {
        assertEquals(AppAccess.UNLOCKED, ApiAppAccess(FixtureStrideApi()).load())
    }

    @Test
    fun `a plan that does not include the app is locked`() = runTest {
        val api = FixtureStrideApi(replacing = mapOf("getMe" to FixtureBodies.lockedMe()))

        assertEquals(AppAccess.LOCKED, ApiAppAccess(api).load())
    }

    @Test
    fun `a server that cannot be reached leaves the answer unknown`() = runTest {
        val api = FixtureStrideApi(unreachable = setOf("getMe"))

        assertEquals(AppAccess.UNKNOWN, ApiAppAccess(api).load())
    }

    @Test
    fun `an answer the app cannot read leaves the answer unknown`() = runTest {
        val api = FixtureStrideApi(replacing = mapOf("getMe" to """{"data":{}}"""))

        assertEquals(AppAccess.UNKNOWN, ApiAppAccess(api).load())
    }

    @Test
    fun `the locked body is the shared one with only app_unlocked changed`() {
        val shared = Json.parseToJsonElement(SharedFixtures.body("getMe")).jsonObject
        val locked = Json.parseToJsonElement(FixtureBodies.lockedMe()).jsonObject

        assertEquals(JsonPrimitive(true), shared.getValue("data").jsonObject["app_unlocked"])
        assertEquals(JsonPrimitive(false), locked.getValue("data").jsonObject["app_unlocked"])
        assertEquals(
            shared.getValue("data").jsonObject - "app_unlocked",
            locked.getValue("data").jsonObject - "app_unlocked"
        )
        assertEquals(shared - "data", locked - "data")
    }
}
