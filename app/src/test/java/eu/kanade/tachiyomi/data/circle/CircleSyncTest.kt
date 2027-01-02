package eu.kanade.tachiyomi.data.circle

import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.ints.shouldBeLessThan
import io.kotest.matchers.shouldBe
import io.mockk.coEvery
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import org.junit.jupiter.api.Test
import tachiyomi.data.circle.CircleAccount
import tachiyomi.data.circle.CircleJson
import tachiyomi.data.circle.CircleOp
import tachiyomi.data.circle.CircleOpResult
import tachiyomi.data.circle.CircleRecord
import tachiyomi.data.circle.CircleRequest
import tachiyomi.data.circle.CircleStorage
import tachiyomi.data.circle.WaitingOp
import java.io.IOException
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.seconds

@OptIn(ExperimentalCoroutinesApi::class)
class CircleSyncTest {

    private val storage = FakeStorage()
    private val connections = mutableListOf<FakeConnection>()
    private val comebacks = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    private val tokens = mockk<CircleTokenStore> { coEvery { get() } returns "token" }
    private val server = mockk<CircleServer> {
        every { connect(any(), any()) } answers { FakeConnection().also(connections::add) }
    }

    private fun TestScope.newSync(): CircleSync {
        val network = mockk<CircleNetwork> { every { comebacks } returns this@CircleSyncTest.comebacks }
        return CircleSync(backgroundScope, storage, server, tokens, network)
    }

    private fun TestScope.connected(sync: CircleSync): FakeConnection {
        sync.start()
        runCurrent()
        return connections.last().apply { welcome() }.also { runCurrent() }
    }

    private fun op(id: String, text: String = "text") = CircleOp(
        op = "op-$id",
        type = CircleOp.Type.Put,
        kind = "comment",
        id = id,
        rev = 0,
        body = buildJsonObject { put("text", JsonPrimitive(text)) },
    )

    @Test
    fun `it does nothing before the user has joined`() = runTest {
        storage.account.value = null
        newSync().start()
        runCurrent()
        connections.shouldBeEmpty()
    }

    @Test
    fun `it goes on where it was and saves what is new`() = runTest {
        storage.account.value = CircleAccount("https://a", "me", epoch = "e", cursor = 7)
        val sync = newSync()
        sync.start()
        runCurrent()
        val connection = connections.single()
        connection.requests.single() shouldBe CircleRequest.Hello(1, 7, "e")
        connection.hear("""{"t":"ready","v":1,"epoch":"e","me":"me","now":1,"reset":false}""")
        val record = """{"kind":"pin","id":"a","author":"b","rev":1,"seq":9,"at":1,"body":{}}"""
        connection.hear("""{"t":"records","cursor":9,"records":[$record]}""")
        connection.hear("""{"t":"synced","cursor":12}""")
        runCurrent()
        storage.records.value.single().id shouldBe "a"
        storage.account.value?.cursor shouldBe 12
        sync.status.value shouldBe CircleSync.Status.Connected
    }

    @Test
    fun `what was done offline goes out in order and is dropped once the server has it`() = runTest {
        storage.enqueue(List(120) { op("$it") })
        val sync = newSync()
        val connection = connected(sync)
        sync.status.value shouldBe CircleSync.Status.Syncing
        val sent = mutableListOf<String>()
        repeat(3) {
            val ops = (connection.requests.last() as CircleRequest.Ops).ops
            sent += ops.map { it.id }
            connection.accept(ops)
            runCurrent()
        }
        sent shouldContainExactly List(120) { "$it" }
        storage.ops.value.shouldBeEmpty()
        sync.status.value shouldBe CircleSync.Status.Connected
    }

    @Test
    fun `messages stay below what the server takes`() = runTest {
        storage.enqueue(List(30) { op("$it", "ж".repeat(4000)) })
        val connection = connected(newSync())
        CircleJson.encodeToString(connection.requests.last()).encodeToByteArray().size shouldBeLessThan 64 * 1024
    }

    @Test
    fun `nothing is lost when the connection is, and the same change is sent again`() = runTest {
        storage.enqueue(listOf(op("a")))
        val sync = newSync()
        val first = connected(sync)
        first.lose(IOException("gone"))
        runCurrent()
        sync.status.value shouldBe CircleSync.Status.Offline
        advanceTimeBy(2.seconds)
        connections.size shouldBe 2
        val second = connections.last().apply { welcome() }
        runCurrent()
        second.requests.last() shouldBe first.requests.last()
    }

    @Test
    fun `it waits longer each time, but not once the network is back`() = runTest {
        every { server.connect(any(), any()) } answers {
            FakeConnection().also(connections::add).also { it.lose(IOException("offline")) }
        }
        newSync().start()
        advanceTimeBy(1.hours)
        connections.size shouldBeLessThan 40
        val before = connections.size
        comebacks.tryEmit(Unit) shouldBe true
        runCurrent()
        connections.size shouldBe before + 1
    }

    @Test
    fun `too much at once is sent again after the pause`() = runTest {
        storage.enqueue(listOf(op("a")))
        val connection = connected(newSync())
        connection.hear("""{"t":"error","code":"rate_limited","retryAfter":30}""")
        advanceTimeBy(29.seconds)
        connection.requests.size shouldBe 2
        advanceTimeBy(2.seconds)
        connection.requests.size shouldBe 3
        storage.ops.value.size shouldBe 1
    }

    @Test
    fun `a device that was signed out stops asking until it is invited again`() = runTest {
        storage.enqueue(listOf(op("a")))
        val sync = newSync()
        connected(sync).lose(CircleClosedException(4001))
        advanceTimeBy(24.hours)
        sync.status.value shouldBe CircleSync.Status.SignedOut
        connections.size shouldBe 1
        storage.ops.value.size shouldBe 1

        sync.retry()
        runCurrent()
        connections.size shouldBe 2
    }

    @Test
    fun `a server that used up its day isn't asked again soon`() = runTest {
        every { server.connect(any(), any()) } answers {
            FakeConnection().also(connections::add).also { it.lose(CircleException(null, 429)) }
        }
        val sync = newSync()
        sync.start()
        advanceTimeBy(1.hours)
        sync.status.value shouldBe CircleSync.Status.Failed
        connections.size shouldBeLessThan 32
    }

    @Test
    fun `syncing once ends by itself, with and without something to send`() = runTest {
        val sync = newSync()
        every { server.connect(any(), any()) } answers {
            FakeConnection(acceptsAll = true).also(connections::add).also { it.welcome() }
        }
        sync.syncOnce()
        storage.enqueue(listOf(op("a")))
        sync.syncOnce()
        storage.ops.value.shouldBeEmpty()
        connections.map { it.isClosed } shouldContainExactly listOf(true, true)
    }

    private class FakeConnection(private val acceptsAll: Boolean = false) : CircleConnection {
        private val received = Channel<String>(Channel.UNLIMITED)
        val requests = mutableListOf<CircleRequest>()
        var isClosed = false

        fun hear(text: String) = check(received.trySend(text).isSuccess)
        fun lose(cause: IOException) = check(received.close(cause))

        fun welcome() {
            hear("""{"t":"ready","v":1,"epoch":"e","me":"me","now":1,"reset":true}""")
            hear("""{"t":"synced","cursor":1}""")
        }

        fun accept(ops: List<CircleOp>) {
            val results = ops.joinToString { """{"op":"${it.op}","ok":true,"rev":1,"seq":1}""" }
            hear("""{"t":"ack","results":[$results]}""")
        }

        override suspend fun receive(): String = received.receive()

        override fun send(text: String) {
            val request = CircleJson.decodeFromString<CircleRequest>(text)
            requests += request
            if (acceptsAll && request is CircleRequest.Ops) accept(request.ops)
        }

        override fun close() {
            isClosed = true
        }
    }

    private class FakeStorage : CircleStorage {
        override val account = MutableStateFlow<CircleAccount?>(CircleAccount("https://a", "me"))
        override val records = MutableStateFlow(emptyList<CircleRecord>())
        override val ops = MutableStateFlow(emptyList<WaitingOp>())

        override suspend fun signIn(server: String, memberId: String) = error("Not for the syncing to do")
        override suspend fun signOut() = error("Not for the syncing to do")

        override suspend fun startOver(epoch: String) {
            records.value = emptyList()
            account.update { it?.copy(epoch = epoch, cursor = 0) }
        }

        override suspend fun save(records: List<CircleRecord>, cursor: Long) {
            this.records.update { it + records }
            account.update { it?.copy(cursor = cursor) }
        }

        override suspend fun enqueue(ops: List<CircleOp>) = this.ops.update { it + ops.map { op -> WaitingOp(op) } }

        override suspend fun settle(results: List<CircleOpResult>) =
            ops.update { ops -> ops.filterNot { op -> results.any { it.op == op.op.op } } }
    }
}
