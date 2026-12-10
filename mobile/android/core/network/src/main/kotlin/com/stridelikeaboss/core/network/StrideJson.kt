package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.infrastructure.Serializer
import kotlinx.serialization.json.Json

/**
 * The JSON the API client reads the server's answers with, its date adapters
 * included. core:data's cache stores each answer through it, so a cached copy
 * decodes as the answer did, and one that a newer contract can no longer read
 * fails the same way.
 */
public val strideJson: Json
    get() = Serializer.kotlinxSerializationJson
