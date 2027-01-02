package eu.kanade.tachiyomi.data.circle

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import kotlinx.serialization.SerializationException
import org.junit.jupiter.api.Test
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.manga.model.ContentType
import kotlin.time.Instant

class CircleImportTest {

    private val now = Instant.fromEpochMilliseconds(1_800_000_000_123)
    private val title = CircleTitle(ContentType.Novel, "Lord of the Mysteries", sourceId = 1, url = "/a")
    private val first = "00000000-0000-4000-8000-000000000001"
    private val answer = "00000000-0000-4000-8000-000000000002"
    private val theirs = "00000000-0000-4000-8000-000000000003"

    private fun comment(id: String, parentId: String? = null) =
        CircleComment(id = id, title = title, text = "text", parentId = parentId, writtenAt = now)

    private fun circle(mine: List<CircleChange> = emptyList(), friends: List<CircleComment> = emptyList()) = Circle(
        mine = CirclePage(
            member = CircleMember("me", "Ana"),
            shares = mine.filterIsInstance<CircleChange.Share>().map { it.share },
            comments = mine.filterIsInstance<CircleChange.Comment>().map { it.comment },
        ),
        friends = listOf(CirclePage(CircleMember("friend", "Ben"), comments = friends)),
        resolved = mine.filterIsInstance<CircleChange.Resolve>().mapTo(mutableSetOf()) { it.commentId },
    )

    @Test
    fun `a file of the version before can be read`() {
        val page = OldCirclePage.decode(
            """{"member":{"id":"$first","name":"Ana"},"updatedAt":"2027-01-01T00:00:00Z",
                "shares":[{"title":{"type":"Novel","title":"A","sourceId":9007199254740993,"url":"/a"},"note":"Good",
                "recipients":["x"],"sharedAt":"2027-01-01T00:00:00Z"}],"resolved":["$first"],"polls":[]}""",
        )
        page.shares.single().title.sourceId shouldBe 9007199254740993
        page.resolved shouldBe setOf(first)
        listOf("", "hello").forEach { shouldThrow<SerializationException> { OldCirclePage.decode(it) } }
    }

    @Test
    fun `answers come after what they answer, and keep their ids`() {
        val page = OldCirclePage(comments = listOf(comment(answer, parentId = first), comment(first)))
        val (changes, waiting) = page.changesFor(circle())
        changes.map { (it as CircleChange.Comment).comment.id } shouldContainExactly listOf(first, answer)
        waiting.shouldBeEmpty()
    }

    @Test
    fun `bringing it along twice adds nothing`() {
        val share = CircleShare(title, "Good", recipients = setOf("old id"), sharedAt = now)
        val page = OldCirclePage(listOf(share), comments = listOf(comment(first)), resolved = setOf(first))
        val (changes) = page.changesFor(circle())
        changes.size shouldBe 3
        (changes.first() as CircleChange.Share).share.recipients.shouldBeEmpty()
        page.changesFor(circle(changes)).first.shouldBeEmpty()
    }

    @Test
    fun `an answer to a friend waits until the friend's comment is there`() {
        val page = OldCirclePage(comments = listOf(comment(answer, parentId = theirs)), resolved = setOf(theirs))
        val (none, waiting) = page.changesFor(circle())
        none.shouldBeEmpty()
        waiting shouldBe setOf(answer, theirs)

        val (changes, left) = page.changesFor(circle(friends = listOf(comment(theirs))), waiting)
        changes.size shouldBe 2
        left.shouldBeEmpty()
    }

    @Test
    fun `what was brought along and deleted since stays deleted`() {
        val page = OldCirclePage(comments = listOf(comment(first), comment(answer, parentId = theirs)))
        page.changesFor(circle(friends = listOf(comment(theirs))), setOf(answer))
            .first.map { (it as CircleChange.Comment).comment.id } shouldContainExactly listOf(answer)
    }
}
