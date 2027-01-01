package eu.kanade.tachiyomi.data.circle

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.serialization.SerializationException
import org.junit.jupiter.api.Test
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.manga.model.ContentType
import kotlin.time.Instant

class CirclePageFileTest {

    private val id = "0b0e5f5e-7c0e-4f0a-9d3b-2f6a1c9d8e7f"
    private val now = Instant.fromEpochMilliseconds(1_800_000_000_123)

    @Test
    fun `a page is the same after it was sent`() {
        val title = CircleTitle(ContentType.Book, "Treasure Island", "R. L. Stevenson", sourceId = 1, url = "a.epub")
        val anchor = CircleAnchor("One", 1.0, 120, text = CircleAnchor.TextSpot(2, 10, 20, "“Fifteen men”"))
        val page = CirclePage(
            member = CircleMember(id, "Zoë"),
            updatedAt = now,
            comments = listOf(CircleComment("c", title, "Ha", anchor = anchor, writtenAt = now)),
            resolved = setOf("x"),
        )
        CirclePageFile.decode(CirclePageFile.encode(page)) shouldBe page
    }

    @Test
    fun `a page of a newer version can be read`() {
        val text = """{"member":{"id":"$id","name":"A","mood":"good"},"updatedAt":"2027-01-01T00:00:00Z","polls":[]}"""
        CirclePageFile.decode(text).member shouldBe CircleMember(id, "A")
    }

    @Test
    fun `a file that isn't a page is refused`() {
        listOf(
            "",
            "hello",
            "{}",
            """{"member":{"id":"../../mine","name":"A"},"updatedAt":"2027-01-01T00:00:00Z"}""",
            """{"member":{"id":"$id","name":" "},"updatedAt":"2027-01-01T00:00:00Z"}""",
        ).forEach { text -> shouldThrow<SerializationException> { CirclePageFile.decode(text) } }
    }
}
