package com.stridelikeaboss.core.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn

/** Whether the device has a network that reaches the internet, which the offline banner shows. */
internal enum class ConnectivityState { Online, Offline }

/** The default network's state, from Android's network callback. */
public class Connectivity internal constructor(private val manager: ConnectivityManager) {
    /**
     * The state now, then each change once. The callback is registered while
     * someone collects, and removed when the last collector stops.
     */
    internal val states: Flow<ConnectivityState> = callbackFlow {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                trySend(capabilities.state())
            }

            override fun onLost(network: Network) {
                trySend(ConnectivityState.Offline)
            }
        }
        trySend(current())
        manager.registerDefaultNetworkCallback(callback)
        awaitClose { manager.unregisterNetworkCallback(callback) }
    }.distinctUntilChanged().conflate()

    /** [states] as whether the device is online. */
    internal val online: Flow<Boolean> = states.map { state -> state == ConnectivityState.Online }

    /**
     * [states] as a [StateFlow] in [scope], such as a view model's, starting
     * from the state now and listening while anything collects it.
     */
    internal fun stateIn(scope: CoroutineScope): StateFlow<ConnectivityState> =
        states.stateIn(scope, SharingStarted.WhileSubscribed(STOP_AFTER_MILLIS), current())

    private fun current(): ConnectivityState =
        manager.getNetworkCapabilities(manager.activeNetwork)?.state() ?: ConnectivityState.Offline

    private fun NetworkCapabilities.state(): ConnectivityState {
        val internet = hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        return if (internet) ConnectivityState.Online else ConnectivityState.Offline
    }

    public companion object {
        /** Keeps listening through a rotation, which stops and starts the collectors. */
        private const val STOP_AFTER_MILLIS = 5_000L

        public fun create(context: Context): Connectivity =
            Connectivity(context.getSystemService(ConnectivityManager::class.java))
    }
}
