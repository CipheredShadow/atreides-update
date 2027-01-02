package eu.kanade.tachiyomi.data.circle

import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import tachiyomi.data.circle.CircleJson
import java.io.IOException
import kotlin.time.Duration.Companion.seconds

/** @param code what the server calls it, or null when something else answered. */
class CircleException(val code: String?, val httpCode: Int = 0) : IOException("The Circle's server refused: $code")

/** @param code why the connection was closed. */
class CircleClosedException(val code: Int) : IOException("The Circle's server closed the connection: $code")

@Serializable
data class CircleSession(val token: String, val member: String)

@Serializable
data class CircleInvite(val id: String, val code: String, val expiresAt: Long)

@Serializable
data class CircleDevices(val devices: List<Device>, val invites: List<OpenInvite> = emptyList()) {
    @Serializable
    data class Device(val id: String, val member: String, val device: String, val since: Long, val isThis: Boolean)

    /** @param member whose device it is for, or null when it lets someone new in. */
    @Serializable
    data class OpenInvite(val id: String, val member: String? = null, val expiresAt: Long)
}

interface CircleConnection : AutoCloseable {
    /** @throws IOException once the connection is lost. */
    suspend fun receive(): String

    fun send(text: String)
}

/** Everything the server of the Circle can be asked. */
@Inject
class CircleServer {

    // Not the client of the sources, which writes headers to the log and opens pages to get past their guards
    private val client by lazy {
        OkHttpClient.Builder()
            .connectTimeout(20.seconds)
            .pingInterval(30.seconds)
            .build()
    }

    suspend fun setUp(server: String, key: String, name: String, device: String): CircleSession =
        request(server, "POST", "setup", body = mapOf("key" to key, "name" to name, "device" to device))

    suspend fun join(invitation: CircleInvitation, name: String, device: String): CircleSession = request(
        server = invitation.server,
        method = "POST",
        path = "join",
        body = mapOf("code" to invitation.code, "name" to name, "device" to device),
    )

    /** @param member whose next device it is for, or null to let someone new in. */
    suspend fun invite(server: String, token: String, member: String? = null): CircleInvite =
        request(server, "POST", "invites", token, listOfNotNull(member?.let { "member" to it }).toMap())

    suspend fun devices(server: String, token: String): CircleDevices = request(server, "GET", "devices", token)

    suspend fun revokeInvite(server: String, token: String, id: String) = tell(server, "DELETE", "invites/$id", token)

    suspend fun removeMember(server: String, token: String, id: String) = tell(server, "DELETE", "members/$id", token)

    suspend fun signOutDevice(server: String, token: String, id: String) = tell(server, "DELETE", "devices/$id", token)

    suspend fun logOut(server: String, token: String) = tell(server, "POST", "logout", token, emptyMap())

    suspend fun leave(server: String, token: String) = tell(server, "POST", "leave", token, emptyMap())

    private suspend fun tell(
        server: String,
        method: String,
        path: String,
        token: String,
        body: Map<String, String>? = null,
    ) = call(server, method, path, token, body).close()

    private suspend inline fun <reified T> request(
        server: String,
        method: String,
        path: String,
        token: String? = null,
        body: Map<String, String>? = null,
    ): T = call(server, method, path, token, body).use { response ->
        withContext(Dispatchers.IO) { decode<T>(response.body.string()) }
    }

    /** @throws CircleException when it is refused. */
    private suspend fun call(
        server: String,
        method: String,
        path: String,
        token: String?,
        body: Map<String, String>?,
    ): Response {
        val content = body?.let { JsonObject(it.mapValues { (_, value) -> JsonPrimitive(value) }).toString() }
        val request = Request.Builder()
            .url("$server/v1/$path".toHttpUrl())
            .method(method, content?.toRequestBody("application/json".toMediaType()))
            .apply { if (token != null) header("Authorization", "Bearer $token") }
            .build()
        val response = client.newCall(request).await()
        if (response.isSuccessful) return response
        throw response.use { refusalOf(it) }
    }

    fun connect(server: String, token: String): CircleConnection {
        val received = Channel<String>(Channel.UNLIMITED)
        val request = Request.Builder()
            .url("$server/v1/sync".toHttpUrl())
            .header("Authorization", "Bearer $token")
            .build()
        val listener = object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                val _ = received.trySend(text)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                val _ = received.close(CircleClosedException(code))
                val _ = webSocket.close(1000, null)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                val cause = response?.let(::refusalOf) ?: t as? IOException ?: IOException(t)
                val _ = received.close(cause)
            }
        }
        val socket = client.newWebSocket(request, listener)
        return object : CircleConnection {
            override suspend fun receive(): String = received.receive()

            override fun send(text: String) {
                // Otherwise the listener hears why not
                val _ = socket.send(text)
            }

            override fun close() {
                val _ = socket.close(1000, null)
                received.cancel()
            }
        }
    }

    private fun refusalOf(response: Response): CircleException {
        val code = try {
            CircleJson.decodeFromString<Refusal>(response.body.string()).code
        } catch (_: SerializationException) {
            null
        } catch (_: IOException) {
            null
        }
        return CircleException(code, response.code)
    }

    private inline fun <reified T> decode(text: String): T = try {
        CircleJson.decodeFromString(text)
    } catch (e: SerializationException) {
        // The address leads somewhere, just not to a Circle
        throw CircleException(null).apply { val _ = initCause(e) }
    }

    @Serializable
    private data class Refusal(val code: String)
}

/** What a friend is sent to let them in: where the server is, and a code it takes once. */
data class CircleInvitation(val server: String, val code: String) {

    override fun toString() = "$server/$code"

    companion object {
        private val pattern = Regex("""(https?://[^\s/]+)/([A-Z0-9]{20})(?![A-Z0-9])""")

        /** Finds it in [text] with whatever was written around it. */
        fun parse(text: String): CircleInvitation? {
            val (address, code) = pattern.find(text)?.destructured ?: return null
            return serverAddressOf(address)?.let { CircleInvitation(it, code) }
        }
    }
}

/** @return the address in [text] without a path, or null when it can't be connected to safely. */
fun serverAddressOf(text: String): String? {
    val trimmed = text.trim()
    val url = (if ("://" in trimmed) trimmed else "https://$trimmed").toHttpUrlOrNull() ?: return null
    // Only for a server that is being tried out on the computer next to it
    val isOwnComputer = url.host in setOf("localhost", "127.0.0.1", "10.0.2.2")
    if (!url.isHttps && !isOwnComputer) return null
    if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
    return url.newBuilder().encodedPath("/").query(null).fragment(null).build().toString().trimEnd('/')
}
