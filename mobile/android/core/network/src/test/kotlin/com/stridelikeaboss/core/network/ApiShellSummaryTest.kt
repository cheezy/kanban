package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

class ApiShellSummaryTest {
    @Test
    fun `the summary is the person's name and the decisions waiting on them`() = runTest {
        assertEquals(ShellSummary(name = "Alex Example", waiting = 4), ApiShellSummary(FixtureStrideApi()).load())
    }

    @Test
    fun `a person the server cannot say leaves the name null and keeps the count`() = runTest {
        val api = FixtureStrideApi(unreachable = setOf("getMe"))

        assertEquals(ShellSummary(name = null, waiting = 4), ApiShellSummary(api).load())
    }

    @Test
    fun `decisions the server cannot list leave the count null and keep the name`() = runTest {
        val api = FixtureStrideApi(unreachable = setOf("listMyDecisions"))

        assertEquals(ShellSummary(name = "Alex Example", waiting = null), ApiShellSummary(api).load())
    }

    @Test
    fun `answers the app cannot read leave both null`() = runTest {
        val api = FixtureStrideApi(replacing = mapOf("getMe" to """{"data":{}}""", "listMyDecisions" to """{}"""))

        assertEquals(ShellSummary(name = null, waiting = null), ApiShellSummary(api).load())
    }
}
