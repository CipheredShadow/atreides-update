package eu.kanade.tachiyomi.data.circle

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.util.system.connectivityManager
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate

@Inject
class CircleNetwork(
    private val context: Context,
) {
    /** Emits when the device gets another connection than it has now. */
    val comebacks: Flow<Unit> = callbackFlow {
        // Registering reports the current one first
        var isKnown = context.connectivityManager.activeNetwork != null
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (!isKnown) {
                    val _ = trySend(Unit)
                }
                isKnown = false
            }
        }
        context.connectivityManager.registerDefaultNetworkCallback(callback)
        awaitClose { context.connectivityManager.unregisterNetworkCallback(callback) }
    }.conflate()
}
