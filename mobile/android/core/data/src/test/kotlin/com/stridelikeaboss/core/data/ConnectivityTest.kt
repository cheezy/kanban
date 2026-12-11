package com.stridelikeaboss.core.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cash.turbine.test
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetworkCapabilities

@RunWith(AndroidJUnit4::class)
class ConnectivityTest {
    private val manager = ApplicationProvider.getApplicationContext<Context>().getSystemService(
        ConnectivityManager::class.java
    )
    private val connectivity = Connectivity(manager)

    @Before
    fun online() {
        shadowOf(manager).setNetworkCapabilities(manager.activeNetwork, capabilities(internet = true))
    }

    @Test
    fun `losing the network switches to offline`() = runTest {
        connectivity.states.test {
            assertEquals(ConnectivityState.Online, awaitItem())

            callback().onLost(requireNotNull(manager.activeNetwork))

            assertEquals(ConnectivityState.Offline, awaitItem())
        }
    }

    @Test
    fun `online reads true with the network and false once it is lost`() = runTest {
        connectivity.online.test {
            assertEquals(true, awaitItem())

            callback().onLost(requireNotNull(manager.activeNetwork))

            assertEquals(false, awaitItem())
        }
    }

    @Test
    fun `a network coming back switches to online`() = runTest {
        shadowOf(manager).setNetworkCapabilities(manager.activeNetwork, null)
        connectivity.states.test {
            assertEquals(ConnectivityState.Offline, awaitItem())

            callback().onCapabilitiesChanged(requireNotNull(manager.activeNetwork), capabilities(internet = true))

            assertEquals(ConnectivityState.Online, awaitItem())
        }
    }

    @Test
    fun `a network without internet reads as offline`() = runTest {
        shadowOf(manager).setNetworkCapabilities(manager.activeNetwork, capabilities(internet = false))

        connectivity.states.test {
            assertEquals(ConnectivityState.Offline, awaitItem())
        }
    }

    @Test
    fun `reports each change once`() = runTest {
        connectivity.states.test {
            assertEquals(ConnectivityState.Online, awaitItem())
            val network = requireNotNull(manager.activeNetwork)

            callback().onCapabilitiesChanged(network, capabilities(internet = true))
            callback().onLost(network)

            assertEquals(ConnectivityState.Offline, awaitItem())
            expectNoEvents()
        }
    }

    @Test
    fun `stops the callback when nobody listens`() = runTest {
        connectivity.states.test {
            awaitItem()
            assertEquals(1, shadowOf(manager).networkCallbacks.size)
            cancelAndIgnoreRemainingEvents()
        }

        assertTrue(shadowOf(manager).networkCallbacks.isEmpty())
    }

    @Test
    fun `as a state it starts from the state now`() = runTest {
        shadowOf(manager).setNetworkCapabilities(manager.activeNetwork, capabilities(internet = false))

        assertEquals(ConnectivityState.Offline, connectivity.stateIn(backgroundScope).value)
    }

    @Test
    fun `as a state it keeps listening for a while after its last collector stops`() = runTest {
        val state = connectivity.stateIn(backgroundScope)
        val collector = launch { state.collect {} }
        runCurrent()
        assertEquals(1, shadowOf(manager).networkCallbacks.size)

        collector.cancel()
        advanceTimeBy(LISTENS_AFTER_MILLIS - 1)
        runCurrent()
        assertEquals("still listening", 1, shadowOf(manager).networkCallbacks.size)

        advanceTimeBy(2)
        runCurrent()
        assertTrue("stopped listening", shadowOf(manager).networkCallbacks.isEmpty())
    }

    private fun callback(): ConnectivityManager.NetworkCallback = shadowOf(manager).networkCallbacks.single()

    private fun capabilities(internet: Boolean): NetworkCapabilities =
        ShadowNetworkCapabilities.newInstance().also { caps ->
            if (internet) shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        }

    private companion object {
        /** Five seconds, long enough for a rotation, written out rather than read from [Connectivity]. */
        const val LISTENS_AFTER_MILLIS = 5_000L
    }
}
