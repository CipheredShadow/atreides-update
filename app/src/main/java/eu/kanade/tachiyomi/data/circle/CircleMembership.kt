package eu.kanade.tachiyomi.data.circle

import android.os.Build
import dev.zacsweers.metro.Inject
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import tachiyomi.data.circle.CircleStorage
import java.io.IOException

/** Who belongs to the Circle, and with which devices. Everything here throws an [IOException] when it didn't work. */
@Inject
class CircleMembership(
    private val storage: CircleStorage,
    private val server: CircleServer,
    private val tokens: CircleTokenStore,
    private val sync: CircleSync,
) {
    val isJoined: Flow<Boolean> = storage.account.map { it != null }.distinctUntilChanged()

    /** Starts the Circle on a server of the user's own, or gets its owner back in with a new key. */
    suspend fun setUp(address: String, key: String, name: String) =
        signIn(address, server.setUp(address, key.trim(), name.trim(), deviceName))

    suspend fun join(invitation: CircleInvitation, name: String) =
        signIn(invitation.server, server.join(invitation, name.trim(), deviceName))

    private suspend fun signIn(address: String, session: CircleSession) {
        tokens.set(session.token)
        storage.signIn(address, session.member)
        sync.retry()
    }

    /** @param member whose next device it is for, or null to let someone new in. */
    suspend fun invite(member: String? = null): CircleInvitation = asMember { address, token ->
        CircleInvitation(address, server.invite(address, token, member).code)
    }

    suspend fun devices(): CircleDevices = asMember(server::devices)

    suspend fun revokeInvite(id: String) = asMember { address, token -> server.revokeInvite(address, token, id) }

    suspend fun removeMember(id: String) = asMember { address, token -> server.removeMember(address, token, id) }

    suspend fun signOutDevice(id: String) = asMember { address, token -> server.signOutDevice(address, token, id) }

    /** Takes the copy of the Circle off this device. The user stays a member. */
    suspend fun logOut() = end(server::logOut)

    suspend fun leave() = end(server::leave)

    private suspend fun end(tell: suspend (String, String) -> Unit) {
        try {
            asMember(tell)
        } catch (e: CircleException) {
            // Nobody left to tell
            if (e.code != "unauthorized") throw e
        }
        tokens.delete()
        storage.signOut()
    }

    private suspend fun <T> asMember(block: suspend (String, String) -> T): T {
        val address = storage.account.first()?.server
        val token = tokens.get()
        if (address == null || token == null) throw CircleException("unauthorized")
        return block(address, token)
    }

    private val deviceName = "${Build.MANUFACTURER} ${Build.MODEL}".trim().take(60).ifEmpty { "Android" }
}
