package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import com.stridelikeaboss.core.network.fixtures.StrideApiOperations
import com.stridelikeaboss.core.network.generated.apis.MobileApi
import com.stridelikeaboss.core.network.generated.models.DecisionItem
import java.io.File
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

internal class FixtureDecodingCasesTest {
    @Test
    fun `the fixtures and the operations that decode them match`() {
        assertEquals(SharedFixtureFiles.names, FixtureOperations.names.sorted())
    }

    @Test
    fun `an unknown enum value decodes without failing`() = runTest {
        val item =
            firstDecision {
                put("kind", JsonPrimitive("brand_new_kind"))
                put("actions", JsonArray(listOf(JsonPrimitive("brand_new_action"))))
            }

        assertEquals(DecisionItem.Kind.unknown_default_open_api, item.kind)
        assertEquals(listOf(DecisionItem.Actions.unknown_default_open_api), item.actions)
    }

    @Test
    fun `a known enum value decodes to its case`() = runTest {
        assertEquals(DecisionItem.Kind.review, firstDecision {}.kind)
    }

    @Test
    fun `details of an unknown shape decode as they are`() = runTest {
        val item = firstDecision { put("details", JsonObject(mapOf("brand_new_key" to JsonPrimitive(1)))) }

        assertEquals(JsonPrimitive(1), item.details["brand_new_key"])
    }

    @Test
    fun `an empty decisions list decodes`() = runTest {
        val body = SharedFixtures.json.parseToJsonElement(SharedFixtures.body("listMyDecisions")).jsonObject
        val page = body.getValue("data").jsonObject + ("items" to JsonArray(emptyList()))
        val api =
            FixtureStrideApi(
                replacing = mapOf("listMyDecisions" to JsonObject(body + ("data" to JsonObject(page))).toString())
            )

        assertTrue(api.listMyDecisions().`data`.items.isEmpty())
    }

    @Test
    fun `an unknown field is ignored`() = runTest {
        val item = firstDecision { put("brand_new_field", JsonObject(mapOf("nested" to JsonPrimitive(true)))) }

        assertEquals(DecisionItem.Kind.review, item.kind)
    }

    @Test
    fun `a null optional field decodes to null`() = runTest {
        val item =
            firstDecision {
                put("task_id", JsonNull)
                put("since", JsonNull)
            }
        val boards = SharedFixtureFiles.changingFirstItem("listMyBoards") { put("workspace", JsonNull) }
        val board = FixtureStrideApi(replacing = mapOf("listMyBoards" to boards)).listMyBoards().`data`.first()

        assertNull(item.taskId)
        assertNull(item.since)
        assertNull(board.workspace)
    }

    @Test
    fun `an optional object decodes when it is there`() = runTest {
        val board = FixtureStrideApi().listMyBoards().`data`.first()

        assertEquals("engineering", board.workspace?.slug)
    }

    @Test
    fun `a response missing a required field fails to decode without crashing`() {
        val decisions = SharedFixtureFiles.changingFirstItem("listMyDecisions") { remove("board_id") }
        val api = FixtureStrideApi(replacing = mapOf("listMyDecisions" to decisions))

        assertThrows(SerializationException::class.java) { runTest { api.listMyDecisions() } }
    }

    @Test
    fun `a response missing a required field that may be null fails to decode`() {
        val body = SharedFixtures.json.parseToJsonElement(SharedFixtures.body("getMyNotificationSettings")).jsonObject
        val settings = JsonObject(body.getValue("data").jsonObject - "time_zone")
        val api = FixtureStrideApi(
            replacing = mapOf("getMyNotificationSettings" to JsonObject(mapOf("data" to settings)).toString())
        )

        assertThrows(SerializationException::class.java) { runTest { api.getMyNotificationSettings() } }
    }

    @Test
    fun `a date with no offset is refused`() {
        val decisions = SharedFixtureFiles.changingFirstItem("listMyDecisions") {
            put("since", JsonPrimitive("2026-11-25T15:00:00"))
        }
        val api = FixtureStrideApi(replacing = mapOf("listMyDecisions" to decisions))

        assertThrows(DateTimeParseException::class.java) { runTest { api.listMyDecisions() } }
    }

    @Test
    fun `a replacement or an unreachable operation that names no operation is refused`() {
        val replacing =
            assertThrows(IllegalArgumentException::class.java) { FixtureStrideApi(replacing = mapOf("getMee" to "{}")) }
        val unreachable =
            assertThrows(IllegalArgumentException::class.java) { FixtureStrideApi(unreachable = setOf("signOut")) }

        assertEquals("No StrideApi operation is named getMee", replacing.message)
        assertEquals("No StrideApi operation is named signOut", unreachable.message)
    }

    @Test
    fun `the revoke answer is read and decoded`() {
        val api = FixtureStrideApi(replacing = mapOf("oauthRevoke" to "[]"))

        assertThrows(SerializationException::class.java) {
            runTest { api.oauthRevoke(FixtureOperations.oauthRevokeRequest) }
        }
    }

    @Test
    fun `the goal filter holds the values the generated client sends`() {
        val generated = MobileApi.FilterListMyGoals.entries.filterNot { it.name == "unknown_default_open_api" }

        assertEquals(generated.map { it.value }, GoalFilter.entries.map { it.value })
    }

    @Test
    fun `the interface has one method for each operation in core network's contract`() {
        val contract = SharedFixtures.json.parseToJsonElement(File("openapi.json").readText()).jsonObject
        val operationIds =
            contract.getValue("paths").jsonObject.values.flatMap { item ->
                item.jsonObject.values.mapNotNull { operation ->
                    (operation as? JsonObject)?.get("operationId")?.jsonPrimitive?.content
                }
            }
        assertEquals(operationIds.sorted(), StrideApiOperations.names.sorted())
    }

    @Test
    fun `an unreachable operation fails as the network does, and every call is heard`() {
        val heard = mutableListOf<String>()
        val api = FixtureStrideApi(unreachable = setOf("getMe"), onCall = { heard += it })

        runTest { api.listMyBoards() }
        assertThrows(IOException::class.java) { runTest { api.getMe() } }

        assertEquals(listOf("listMyBoards", "getMe"), heard)
    }

    @Test
    fun `an operation without a fixture fails clearly`() {
        val error = assertThrows(IllegalArgumentException::class.java) { SharedFixtures.body("noSuchOperation") }

        assertEquals("No shared fixture is named noSuchOperation.json", error.message)
    }

    private suspend fun firstDecision(change: MutableMap<String, JsonElement>.() -> Unit): DecisionItem {
        val decisions = SharedFixtureFiles.changingFirstItem("listMyDecisions", change)
        return FixtureStrideApi(replacing = mapOf("listMyDecisions" to decisions))
            .listMyDecisions()
            .`data`
            .items
            .first()
    }
}
