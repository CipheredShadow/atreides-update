package tachiyomi.data.circle

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldNotContain
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Test
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.domain.source.model.BookSourceIds
import java.io.File
import kotlin.time.Instant

class CircleMappingTest {

    private val me = "11111111-1111-4111-8111-111111111111"
    private val friend = "22222222-2222-4222-8222-222222222222"
    private val now = Instant.fromEpochMilliseconds(1_800_000_000_123)
    private val title = CircleTitle(ContentType.Novel, "Lord of the Mysteries", sourceId = Long.MIN_VALUE, url = "/a")

    private fun comment(id: String, text: String = "text", title: CircleTitle = this.title) =
        CircleComment(id = id, title = title, text = text, writtenAt = now)

    private fun waiting(change: CircleChange, by: String = me) = WaitingOp(change.toOp(by))

    /** What the server makes of a change. */
    private fun saved(change: CircleChange, by: String = friend): CircleRecord {
        val op = change.toOp(by)
        return CircleRecord(op.id, op.kind, by, rev = 1, audience = op.audience, body = op.body)
    }

    private val members = listOf(me to true, friend to false).map { (id, isOwner) ->
        val body = """{"name":"${if (isOwner) "Ana" else "Ben"}","isOwner":$isOwner,"isActive":true}"""
        CircleRecord(id, CircleKind.MEMBER, id, rev = 1, body = Json.parseToJsonElement(body).jsonObject)
    }

    @Test
    fun `the examples the server is tested with are read and written the same`() {
        val examples = Json.parseToJsonElement(File("../backend/tests/fixtures/protocol.json").readText())
            .jsonObject.getValue("ops").jsonArray
        examples.map { CircleJson.encodeToJsonElement(CircleOp.serializer(), CircleJson.decodeFromJsonElement(it)) }
            .shouldContainExactly(examples)
    }

    @Test
    fun `what was shared comes back the same`() {
        val anchor = CircleAnchor("Chapter 5", 5.0, 40, text = CircleAnchor.TextSpot(0, 1, 5, "fool"))
        val share = CircleShare(title, "Good", rating = 9, recipients = setOf(me), sharedAt = now)
        val reading = CircleReading(title, CircleStatus.Reading, chapter = 5.5, updatedAt = now)
        val comment = comment("c").copy(anchor = anchor, opensAfterChapter = 9.0, opensOn = now, audience = setOf(me))
        val changes = listOf(CircleChange.Share(share), CircleChange.SetReading(reading), CircleChange.Comment(comment))
        val circle = checkNotNull(circleOf(me, members + changes.map { saved(it) }, emptyList()))
        val page = circle.friends.single()
        page.shares.single() shouldBe share
        page.readings.single() shouldBe reading
        page.comments.single() shouldBe comment
    }

    @Test
    fun `there is no Circle before its members are known`() {
        circleOf(me, emptyList(), emptyList()) shouldBe null
    }

    @Test
    fun `what wasn't sent yet is there already, and says so`() {
        val ops = listOf(
            waiting(CircleChange.Comment(comment("a"))),
            waiting(CircleChange.Comment(comment("b"))).copy(refusal = "missing"),
            waiting(CircleChange.Rename("Anna")),
        )
        val circle = checkNotNull(circleOf(me, members, ops))
        circle.mine.comments.map { it.delivery } shouldContainExactly
            listOf(CircleComment.Delivery.Waiting, CircleComment.Delivery.Refused)
        circle.mine.member.name shouldBe "Anna"
        circle.mine.member.isOwner shouldBe true
    }

    @Test
    fun `what was taken back is gone before the server knows`() {
        val records = members + saved(CircleChange.Comment(comment("a")), by = me)
        val ops = listOf(waiting(CircleChange.DeleteComment("a")))
        checkNotNull(circleOf(me, records, ops)).mine.comments shouldBe emptyList()
    }

    @Test
    fun `a conversation settled by anyone is settled for all`() {
        val records = members + saved(CircleChange.Comment(comment("a")))
        val settled = waiting(CircleChange.Resolve("a", isResolved = true))
        checkNotNull(circleOf(me, records, listOf(settled))).threads.single().isResolved shouldBe true
        val reopened = records + saved(CircleChange.Resolve("a", isResolved = false), by = me)
        checkNotNull(circleOf(me, reopened, emptyList())).threads.single().isResolved shouldBe false
    }

    @Test
    fun `who left stays for what they wrote`() {
        val left = members[1].copy(body = Json.parseToJsonElement("""{"name":"Ben","isActive":false}""").jsonObject)
        val records = listOf(members[0], left)
        checkNotNull(circleOf(me, records, emptyList())).friends shouldBe emptyList()
        val wrote = records + saved(CircleChange.Comment(comment("a")))
        checkNotNull(circleOf(me, wrote, emptyList())).friends.single().member.isActive shouldBe false
    }

    @Test
    fun `a record of a newer app doesn't get in the way of the rest`() {
        val strange = CircleRecord("x", CircleKind.COMMENT, friend, 1, body = Json.parseToJsonElement("{}").jsonObject)
        val records = members + strange + saved(CircleChange.Comment(comment("a")))
        checkNotNull(circleOf(me, records, emptyList())).threads.single().id shouldBe "a"
    }

    @Test
    fun `where a file is kept and what it is called never leave the device`() {
        listOf(0L, BookSourceIds.DEVICE, BookSourceIds.DROPBOX, BookSourceIds.PAPER).forEach { source ->
            val book = CircleTitle(ContentType.Book, "Treasure Island", sourceId = source, url = "private/place")
            val share = CircleShare(book, "", sharedAt = now)
            CircleChange.Share(share).toOp(me).body.toString() shouldNotContain "private"
        }
        val book = CircleTitle(ContentType.Book, "Treasure Island", sourceId = BookSourceIds.DEVICE, url = "a")
        val written = comment("c", title = book).copy(anchor = CircleAnchor("private.epub", -1.0, 40))
        CircleChange.Comment(written).toOp(me).body.toString() shouldNotContain "private"
    }

    @Test
    fun `the same title is the same record every time`() {
        val share = CircleShare(title, "one", sharedAt = now)
        val again = share.copy(title = title.copy(title = "Lord of the mysteries!"), note = "two")
        CircleChange.Share(share).toOp(me).id shouldBe CircleChange.Share(again).toOp(me).id
        CircleChange.Unshare(title.key).toOp(me).id shouldBe CircleChange.Share(share).toOp(me).id
    }
}
