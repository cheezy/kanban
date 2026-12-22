package com.stridelikeaboss.core.push

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Which text reads as a push's count. */
@RunWith(Parameterized::class)
class PushMessageCountTest(
    @Suppress("unused") private val name: String,
    private val text: String,
    private val count: Int?
) {
    @Test
    fun `a count is a whole number or not one at all`() {
        assertEquals(count, PushMessage.of(mapOf("count" to text), messageId = null).count)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun counts(): List<Array<Any?>> = listOf(
            arrayOf("seven", "7", 7),
            arrayOf("zero", "0", 0),
            arrayOf("the largest", "2147483647", Int.MAX_VALUE),
            arrayOf("past the largest", "2147483648", null),
            arrayOf("a boolean", "true", null),
            arrayOf("negative", "-1", null),
            arrayOf("a fraction", "1.5", null),
            arrayOf("signed", "+3", null),
            arrayOf("empty", "", null),
            arrayOf("blank", " ", null),
            arrayOf("spaced", " 3", null),
            arrayOf("other digits", "\u0663", null),
            arrayOf("a word", "three", null)
        )
    }
}
