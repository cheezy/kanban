package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.infrastructure.Serializer
import kotlinx.serialization.json.Json

/**
 * Sets up the generated client's one Json before its first use, after which it
 * refuses a change. An optional field left unset stays out of a request, since
 * the server reads an explicit null as "clear this" or refuses it. A required
 * field that may be null has no default, so it is still sent as null.
 */
internal object StrideJsonSetup {
    val json: Json

    init {
        Serializer.kotlinxSerializationJsonConfiguration = { encodeDefaults = false }
        json = Serializer.kotlinxSerializationJson
    }
}

/**
 * The JSON the API client sends its requests and reads the server's answers
 * with, its date adapters included. core:data's cache stores each answer
 * through it, so a cached copy decodes as the answer did, and one that a newer
 * contract can no longer read fails the same way.
 */
public val strideJson: Json
    get() = StrideJsonSetup.json
