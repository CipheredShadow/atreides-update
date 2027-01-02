package eu.kanade.tachiyomi.data.circle

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.channels.SendChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerializationException
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import tachiyomi.core.common.util.system.logcat
import tachiyomi.data.circle.CIRCLE_PROTOCOL
import tachiyomi.data.circle.CircleAccount
import tachiyomi.data.circle.CircleJson
import tachiyomi.data.circle.CircleMessage
import tachiyomi.data.circle.CircleOp
import tachiyomi.data.circle.CircleRequest
import tachiyomi.data.circle.CircleStorage
import java.io.IOException
import kotlin.random.Random
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/** Keeps this device and the server of the Circle the same while the app is open. */
@Inject
@SingleIn(AppScope::class)
class CircleSync(
    @AppCoroutineScope private val scope: CoroutineScope,
    private val storage: CircleStorage,
    private val server: CircleServer,
    private val tokens: CircleTokenStore,
    private val network: CircleNetwork,
) {
    val status: StateFlow<Status>
        field = MutableStateFlow(Status.Offline)

    private var job: Job? = null

    /** One connection at a time, as the server ends the earlier one of a device. */
    private val connection = Mutex()
    private val retries = Channel<Unit>(Channel.CONFLATED)

    fun start() {
        if (job?.isActive == true) return
        job = scope.launch {
            storage.account.map { it?.run { server to memberId } }.distinctUntilChanged().collectLatest { account ->
                if (account != null) keepConnected()
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        status.value = Status.Offline
    }

    /** Tries again at once, also after the user signed in again. */
    fun retry() {
        val _ = retries.trySend(Unit)
    }

    /** Whether something the user did is still only on this device. */
    suspend fun hasWaiting(): Boolean = storage.ops.first().any { it.refusal == null }

    /** Sends and fetches everything once, for when the app isn't open. */
    suspend fun syncOnce() {
        if (job?.isActive == true) return
        connection.withLock {
            val account = storage.account.first() ?: return
            val token = tokens.get() ?: return
            converse(account, token, staysOpen = false)
        }
    }

    private suspend fun keepConnected() {
        var failures = 0
        // Trying again by itself every now and then isn't news
        var isAsked = true
        while (true) {
            val stop = connection.withLock {
                try {
                    if (isAsked) status.value = Status.Syncing
                    val account = storage.account.first() ?: return
                    val token = tokens.get() ?: throw CircleException("unauthorized")
                    converse(account, token, staysOpen = true) { failures = 0 }
                    null
                } catch (e: IOException) {
                    logcat(LogPriority.INFO) { "The Circle is not connected: ${e.message}" }
                    // Once a day's share is used up, asking again soon only uses more of it
                    if (e is CircleException && e.code != "unauthorized") failures = maxOf(failures, LONG_WAIT)
                    statusAfter(e)
                } catch (e: SerializationException) {
                    logcat(LogPriority.ERROR) { "Can't read what the Circle's server sent: ${e::class.simpleName}" }
                    Status.Failed
                }
            }
            status.value = stop ?: Status.Offline
            val isFinal = stop == Status.SignedOut || stop == Status.Outdated
            isAsked = waitForRetry(if (isFinal) null else waitAfter(failures++))
        }
    }

    private fun statusAfter(e: IOException): Status = when {
        e is CircleException && e.code == "unauthorized" -> Status.SignedOut
        e is CircleClosedException && e.code == CLOSED_SIGNED_OUT -> Status.SignedOut
        e is CircleClosedException && e.code == CLOSED_VERSION -> Status.Outdated
        e is CircleException -> Status.Failed
        else -> Status.Offline
    }

    /**
     * @param wait null to only go on when the user asks for it.
     * @return whether the user or the network asked for it before the time was up.
     */
    private suspend fun waitForRetry(wait: Duration?): Boolean {
        if (wait == null) {
            retries.receive()
            return true
        }
        return withTimeoutOrNull(wait) { merge(network.comebacks, retries.receiveAsFlow()).first() } != null
    }

    private suspend fun converse(
        account: CircleAccount,
        token: String,
        staysOpen: Boolean,
        onSynced: () -> Unit = {},
    ) = coroutineScope {
        server.connect(account.server, token).use { connection ->
            val synced = CompletableDeferred<Unit>()
            val answers = Channel<CircleMessage>(Channel.UNLIMITED)
            connection.send(CircleRequest.Hello(CIRCLE_PROTOCOL, account.cursor, account.epoch))
            // Losing the connection ends both directions
            val receiver = launch { receive(connection, synced, answers) }
            synced.await()
            onSynced()
            send(connection, answers, staysOpen)
            receiver.cancel()
        }
    }

    private suspend fun receive(
        connection: CircleConnection,
        synced: CompletableDeferred<Unit>,
        answers: SendChannel<CircleMessage>,
    ) {
        while (true) {
            when (val message = CircleJson.decodeFromString<CircleMessage>(connection.receive())) {
                is CircleMessage.Ready -> if (message.reset) storage.startOver(message.epoch)
                is CircleMessage.Records -> storage.save(message.records, message.cursor)
                is CircleMessage.Synced -> {
                    storage.save(emptyList(), message.cursor)
                    val _ = synced.complete(Unit)
                }
                is CircleMessage.Ack -> {
                    storage.settle(message.results)
                    answers.send(message)
                }
                is CircleMessage.Error -> {
                    if (message.code != "rate_limited") throw CircleException(message.code)
                    answers.send(message)
                }
            }
        }
    }

    private fun CircleConnection.send(request: CircleRequest) = send(CircleJson.encodeToString(request))

    /** Waits for each answer, so that what is sent again after a lost connection is never more than one message. */
    private suspend fun send(connection: CircleConnection, answers: ReceiveChannel<CircleMessage>, staysOpen: Boolean) {
        while (true) {
            val waiting = storage.ops.map { ops -> ops.filter { it.refusal == null }.map { it.op } }
            val batch = batchOf(
                waiting.first { ops ->
                    if (staysOpen) status.value = if (ops.isEmpty()) Status.Connected else Status.Syncing
                    ops.isNotEmpty() || !staysOpen
                },
            )
            if (batch.isEmpty()) return
            connection.send(CircleRequest.Ops(batch))
            val answer = answers.receive()
            if (answer is CircleMessage.Error) delay((answer.retryAfter ?: 1).seconds)
        }
    }

    private fun batchOf(ops: List<CircleOp>): List<CircleOp> {
        var size = 0
        return ops.take(MAX_OPS).takeWhile { op ->
            size += CircleJson.encodeToString(op).encodeToByteArray().size + 1
            size <= MAX_BYTES || op === ops.first()
        }
    }

    enum class Status {
        Connected,
        Syncing,
        Offline,

        /** The server can't be used right now, which goes on by itself later. */
        Failed,

        /** Needs a new invitation. */
        SignedOut,

        /** Needs a newer version of the app. */
        Outdated,
    }

    private companion object {
        const val CLOSED_SIGNED_OUT = 4001
        const val CLOSED_VERSION = 4002
        const val MAX_OPS = 50
        const val MAX_BYTES = 60_000
        const val LONG_WAIT = 8

        /** Twice as long each time up to five minutes, and not for everyone at the same moment. */
        fun waitAfter(failures: Int): Duration =
            minOf(1.seconds * (1 shl failures.coerceAtMost(9)), 5.minutes) * Random.nextDouble(0.5, 1.0)
    }
}
