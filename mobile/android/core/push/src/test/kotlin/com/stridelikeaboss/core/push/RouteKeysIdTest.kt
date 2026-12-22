package com.stridelikeaboss.core.push

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Which text reads as an id. */
@RunWith(Parameterized::class)
class RouteKeysIdTest(@Suppress("unused") private val name: String, private val text: String, private val id: Int?) {
    @Test
    fun `an id reads as a positive number or not at all`() {
        val keys = RouteKeys.of(mapOf("kind" to "review_requested", "task_id" to text, "board_id" to text)::get)

        assertEquals(RouteKeys("review_requested", taskId = id, boardId = id), keys)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun ids(): List<Array<Any?>> = listOf(
            arrayOf("one", "1", 1),
            arrayOf("the largest", "2147483647", Int.MAX_VALUE),
            arrayOf("past the largest", "2147483648", null),
            arrayOf("zero", "0", null),
            arrayOf("signed", "+7", null),
            arrayOf("negative", "-7", null),
            arrayOf("empty", "", null),
            arrayOf("spaced", " 7", null),
            arrayOf("other digits", "\u0667", null),
            arrayOf("words", "seven", null)
        )
    }
}
