package com.stridelikeaboss.core.network.fixtures

import com.stridelikeaboss.core.network.generated.infrastructure.Serializer
import kotlinx.serialization.json.Json

/**
 * The example responses in `mobile/shared/fixtures`, each the whole body of
 * one operation's success, named by its `operationId`. Debug builds carry them
 * as Java resources; release builds carry neither them nor this object.
 */
internal object SharedFixtures {
    /** The JSON the generated client decodes with, so a fixture reads as a response would. */
    val json: Json get() = Serializer.kotlinxSerializationJson

    /** The body of [operationId]'s fixture; fails when there is none. */
    fun body(operationId: String): String {
        val stream =
            SharedFixtures::class.java.getResourceAsStream("/$operationId.json")
                ?: throw IllegalArgumentException("No shared fixture is named $operationId.json")
        return stream.use { it.readBytes().decodeToString() }
    }

    /** Whether [operationId] has a fixture; one with none answers with no body. */
    fun has(operationId: String): Boolean = SharedFixtures::class.java.getResource("/$operationId.json") != null
}
