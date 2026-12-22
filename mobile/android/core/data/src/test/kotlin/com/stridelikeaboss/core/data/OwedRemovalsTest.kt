package com.stridelikeaboss.core.data

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class OwedRemovalsTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val list by lazy { File(folder.root, "owed") }

    /** A folder where the next list would be written, which refuses the write. */
    private val blocker by lazy { File("${list.path}${OwedRemovals.FRESH}") }

    @Test
    fun `an id the file took is owed by the next launch too`() {
        assertTrue(OwedRemovals { list }.add("target:3"))

        assertTrue("target:3" in OwedRemovals { list })
    }

    @Test
    fun `a write that fails says so and keeps the ids already written`() {
        val owed = OwedRemovals { list }
        owed.add("target:3")
        blocker.mkdir()

        assertFalse(owed.add("target:7"))

        assertEquals(listOf("target:3"), list.readLines())
    }

    @Test
    fun `an id whose write failed is written when it is owed again`() {
        blocker.mkdir()
        val owed = OwedRemovals { list }
        owed.add("target:3")
        blocker.delete()

        assertTrue(owed.add("target:3"))

        assertEquals(listOf("target:3"), list.readLines())
    }

    @Test
    fun `settling one id keeps the others and the last one takes the file`() {
        val owed = OwedRemovals { list }
        owed.add("target:3")
        owed.add("target:7")

        owed.settle("target:3")
        assertEquals(listOf("target:7"), list.readLines())

        owed.settle("target:7")
        assertFalse(list.exists())
    }
}
