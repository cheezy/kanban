package com.stridelikeaboss.core.network.fixtures

import com.stridelikeaboss.core.network.StrideApi

/** The `operationId` of each [StrideApi] method, which is the method's name. */
internal object StrideApiOperations {
    /** Every method's name, one per method, so an overload shows as a repeat. */
    // A suspend function compiles to one JVM method under its own name; '$' names are synthetic.
    val names: List<String> = StrideApi::class.java.methods.map { it.name }.filterNot { '$' in it }

    val ids: Set<String> = names.toSet()
}
