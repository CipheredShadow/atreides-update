package tachiyomi.data.circle

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

/** What the app and the server of the Circle send each other. docs/circle/SYNC_PROTOCOL.md explains it. */
val CircleJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    classDiscriminator = "t"
}

const val CIRCLE_PROTOCOL = 1

object CircleKind {
    const val MEMBER = "member"
    const val SHARE = "share"
    const val READING = "reading"
    const val COMMENT = "comment"
    const val RESOLVED = "resolved"
}

/**
 * A change on its way to the server.
 *
 * @param op makes sending it twice do nothing the second time.
 * @param rev the version of the record that was changed.
 */
@Serializable
data class CircleOp(
    val op: String,
    val type: Type,
    val kind: String,
    val id: String,
    val rev: Int? = null,
    val body: JsonObject? = null,
    val audience: List<String>? = null,
) {
    @Serializable
    enum class Type {
        @SerialName("put")
        Put,

        @SerialName("delete")
        Delete,
    }
}

/** @param refusal why the server will never take [op], or null while it waits to be sent. */
data class WaitingOp(val op: CircleOp, val refusal: String? = null)

/** @param closed whether its words are kept back until the date in its body. */
@Serializable
data class CircleRecord(
    val id: String,
    val kind: String,
    val author: String,
    val rev: Int,
    val deleted: Boolean = false,
    val closed: Boolean = false,
    val audience: List<String>? = null,
    val body: JsonObject? = null,
)

@Serializable
data class CircleOpResult(val op: String, val ok: Boolean, val code: String? = null)

@Serializable
sealed interface CircleMessage {
    /** @param reset whether what this device has is of no use to this server. */
    @Serializable
    @SerialName("ready")
    data class Ready(val epoch: String, val me: String, val reset: Boolean) : CircleMessage

    @Serializable
    @SerialName("records")
    data class Records(val records: List<CircleRecord>, val cursor: Long) : CircleMessage

    @Serializable
    @SerialName("synced")
    data class Synced(val cursor: Long) : CircleMessage

    @Serializable
    @SerialName("ack")
    data class Ack(val results: List<CircleOpResult>) : CircleMessage

    /** @param retryAfter seconds. */
    @Serializable
    @SerialName("error")
    data class Error(val code: String, val retryAfter: Int? = null) : CircleMessage
}

@Serializable
sealed interface CircleRequest {
    @Serializable
    @SerialName("hello")
    data class Hello(val v: Int, val cursor: Long, val epoch: String) : CircleRequest

    @Serializable
    @SerialName("ops")
    data class Ops(val ops: List<CircleOp>) : CircleRequest
}
