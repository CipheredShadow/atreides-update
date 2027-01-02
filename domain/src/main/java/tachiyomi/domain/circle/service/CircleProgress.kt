package tachiyomi.domain.circle.service

import tachiyomi.domain.chapter.model.Chapter
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.manga.model.ContentType

/** How far the user has read their own copy of a title, which can come from another source than a friend's. */
data class CircleProgress(val type: ContentType, val chapters: List<Chapter>) {

    val lastReadChapter: Double? = chapters
        .filter { it.read && it.isRecognizedNumber && type != ContentType.Book }
        .maxOfOrNull { it.chapterNumber }

    /** Only for a book in one file, as what the files of others hold can't be compared. */
    val percent: Int? = chapters.singleOrNull()
        ?.takeIf { type == ContentType.Book }
        ?.let { if (it.read) 100 else it.lastPageRead * 100 / ContentType.TEXT_PROGRESS_MAX }

    val isStarted: Boolean = chapters.any { it.read || it.lastPageRead > 0 }

    fun hasRead(chapter: Double): Boolean = lastReadChapter?.let { it >= chapter } == true

    /** Sources name the same chapter differently, so its name only counts when it has no number. */
    fun chaptersAt(anchor: CircleAnchor): List<Chapter> {
        // The one file of a book is named differently on every device
        if (type == ContentType.Book && chapters.size == 1) return chapters
        return chapters.filter {
            if (anchor.chapterNumber >= 0) {
                it.chapterNumber == anchor.chapterNumber
            } else {
                it.name == anchor.chapterName
            }
        }
    }

    fun hasReached(anchor: CircleAnchor): Boolean {
        // What is said about a whole chapter can give away its end, while a book in one file has no end to wait for
        val isReadToOpen = anchor.isWholeChapter && type != ContentType.Book
        // A chapter that was never opened is also at its first page
        val isAtPlace = chaptersAt(anchor).any {
            it.read || (!isReadToOpen && it.lastPageRead >= anchor.progress.coerceAtLeast(1))
        }
        val isPastChapter = anchor.chapterNumber >= 0 &&
            chapters.any { it.chapterNumber > anchor.chapterNumber && (it.read || it.lastPageRead > 0) }
        return isAtPlace || isPastChapter
    }

    companion object {
        val None = CircleProgress(ContentType.Manga, emptyList())
    }
}
