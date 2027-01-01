package tachiyomi.domain.circle

import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import tachiyomi.domain.chapter.model.Chapter
import tachiyomi.domain.circle.interactor.ExchangeCirclePages
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.repository.CircleRepository
import tachiyomi.domain.circle.service.CircleLock
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.domain.circle.service.lockFor
import tachiyomi.domain.manga.model.ContentType
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

class CircleTest {

    private val now = Instant.fromEpochSeconds(1_800_000_000)
    private val title = CircleTitle(ContentType.Novel, "Lord of the Mysteries", sourceId = 1, url = "/a")

    private fun page(id: String, vararg comments: CircleComment, updatedAt: Instant = now) =
        CirclePage(CircleMember(id, id), updatedAt, comments = comments.toList())

    private fun comment(
        id: String = "c",
        parentId: String? = null,
        anchor: CircleAnchor? = null,
        opensAfterChapter: Double? = null,
        opensOn: Instant? = null,
    ) = CircleComment(id, title, "text", parentId, anchor, opensAfterChapter, opensOn, now)

    private fun chapter(number: Double, read: Boolean = false, progress: Int = 0) =
        Chapter.create().copy(
            name = "Chapter $number",
            number = number.toString(),
            read = read,
            lastPageRead = progress,
        )

    private fun lockOf(comment: CircleComment, vararg chapters: Chapter, isAtPlace: Boolean = false) =
        Circle(page("me"), listOf(page("friend", comment))).threads.single()
            .lockFor(CircleProgress(ContentType.Novel, chapters.toList()), now, isAtPlace)

    @Test
    fun `the same title from two sources is one entry`() {
        val other = title.copy(title = "Lord of the mysteries!", sourceId = 2, url = "/b")
        val mine = page("me").copy(shares = listOf(CircleShare(title, "one", sharedAt = now)))
        val theirs = page("friend").copy(
            shares = listOf(CircleShare(other, "two", recipients = setOf("me"), sharedAt = now - 1.days)),
        )
        val entry = Circle(mine, listOf(theirs)).shelf.single()
        entry.shares.map { it.value.note } shouldBe listOf("two", "one")
        entry.isFor("me") shouldBe true
        entry.isFor("friend") shouldBe false
    }

    @Test
    fun `a novel and a manga of the same name are two entries`() {
        val manga = title.copy(type = ContentType.Manga)
        val shares = listOf(title, manga).map { CircleShare(it, "", sharedAt = now) }
        Circle(page("me").copy(shares = shares), emptyList()).shelf.size shouldBe 2
    }

    @Test
    fun `a title without letters still has a key of its own`() {
        (title.copy(title = "...").key == title.copy(title = "!!!").key) shouldBe false
    }

    @Test
    fun `an answer from another member belongs to its conversation`() {
        val thread = Circle(page("me", comment("a")), listOf(page("friend", comment("b", parentId = "a"))))
            .threads.single()
        thread.replies.single().member.id shouldBe "friend"
    }

    @Test
    fun `a comment on a chapter that wasn't read is closed until it is`() {
        val spot = CircleAnchor.TextSpot(section = 0, start = 10, end = 14, quote = "fool")
        val anchored = comment(anchor = CircleAnchor("Chapter 5", 5.0, progress = 4000, text = spot))
        lockOf(anchored, chapter(5.0)).shouldBeInstanceOf<CircleLock.AtPlace>()
        lockOf(anchored, chapter(5.0, progress = 3999)).shouldBeInstanceOf<CircleLock.AtPlace>()
        lockOf(anchored, chapter(5.0, progress = 4000)) shouldBe null
        lockOf(anchored, chapter(5.0, read = true)) shouldBe null
        lockOf(anchored, chapter(5.0), chapter(6.0, read = true)) shouldBe null
        lockOf(anchored, chapter(5.0), isAtPlace = true) shouldBe null
    }

    @Test
    fun `a comment on a whole chapter opens once the chapter is read`() {
        val anchored = comment(anchor = CircleAnchor("Chapter 5", 5.0, progress = 0))
        lockOf(anchored, chapter(5.0, progress = 9000), isAtPlace = true).shouldBeInstanceOf<CircleLock.AtPlace>()
        lockOf(anchored, chapter(5.0, read = true)) shouldBe null
        lockOf(anchored, chapter(5.0), chapter(6.0, progress = 1)) shouldBe null
    }

    @Test
    fun `a comment on the first page is closed until the chapter is opened`() {
        val first = comment(anchor = CircleAnchor("Chapter 1", 1.0, progress = 0, page = CircleAnchor.PageSpot(0)))
        lockOf(first, chapter(1.0)).shouldBeInstanceOf<CircleLock.AtPlace>()
    }

    @Test
    fun `a chapter without a number is found by its name alone`() {
        val anchored = comment(anchor = CircleAnchor("Afterword", -1.0, progress = 0, page = CircleAnchor.PageSpot(0)))
        val afterword = Chapter.create().copy(name = "Afterword", read = true)
        lockOf(anchored, chapter(9.0, read = true)).shouldBeInstanceOf<CircleLock.AtPlace>()
        lockOf(anchored, afterword) shouldBe null
    }

    @Test
    fun `a book in one file is found whatever the file is called`() {
        val anchored = comment(anchor = CircleAnchor("Treasure Island (1).epub", -1.0, progress = 5000))
        val mine = Chapter.create().copy(name = "treasure.epub", lastPageRead = 6000)
        val progress = CircleProgress(ContentType.Book, listOf(mine))
        progress.hasReached(checkNotNull(anchored.anchor)) shouldBe true
        progress.percent shouldBe 60
    }

    @Test
    fun `a time capsule opens at its chapter or on its day, wherever it is read`() {
        val byChapter = comment(opensAfterChapter = 30.0)
        lockOf(byChapter, chapter(29.0, read = true), isAtPlace = true) shouldBe CircleLock.AfterChapter(30.0)
        lockOf(byChapter, chapter(30.0, read = true)) shouldBe null
        lockOf(comment(opensOn = now + 1.days)) shouldBe CircleLock.UntilDate(now + 1.days)
        lockOf(comment(opensOn = now)) shouldBe null
    }

    @Test
    fun `a member's own comments are never closed to them`() {
        val mine = Circle(page("me", comment(opensOn = now + 1.days, opensAfterChapter = 30.0)), emptyList())
        mine.threads.single().lockFor(CircleProgress.None, now) shouldBe null
    }

    @Test
    fun `only newer pages of others are taken`() = runTest {
        val repository = FakeRepository(Circle(page("me"), emptyList()))
        val exchange = ExchangeCirclePages(repository)

        exchange.check(page("me")) shouldBe ExchangeCirclePages.Result.Mine
        exchange.check(page("friend")) shouldBe ExchangeCirclePages.Result.NewMember

        exchange.accept(page("friend", comment()))
        exchange.accept(page("friend", comment()))
        exchange.accept(page("friend", updatedAt = now - 1.days))
        repository.circle.value?.threads?.size shouldBe 1

        exchange.accept(page("friend", updatedAt = now + 1.days))
        repository.circle.value?.threads?.size shouldBe 0
        repository.circle.value?.friends?.size shouldBe 1
    }

    private class FakeRepository(circle: Circle) : CircleRepository {
        override val circle = MutableStateFlow<Circle?>(circle)

        override suspend fun createMine(name: String) = Unit
        override suspend fun updateMine(change: (CirclePage) -> CirclePage) = Unit
        override suspend fun removePage(memberId: String) = Unit
        override suspend fun savePage(page: CirclePage) {
            val before = circle.value ?: return
            circle.value = before.copy(friends = before.friends.filterNot { it.member.id == page.member.id } + page)
        }
    }
}
