package tachiyomi.domain.circle.model

import kotlinx.serialization.Serializable
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.domain.manga.model.Manga
import kotlin.time.Instant

/**
 * Everything one member shares. Only its member writes it, so a newer page always replaces an older one whole, and
 * pages never have to be merged with each other.
 */
@Serializable
data class CirclePage(
    val member: CircleMember,
    val updatedAt: Instant,
    val shares: List<CircleShare> = emptyList(),
    val readings: List<CircleReading> = emptyList(),
    val comments: List<CircleComment> = emptyList(),
    /** Ids of the comments, by anyone, this member marked as settled. */
    val resolved: Set<String> = emptySet(),
)

@Serializable
data class CircleMember(val id: String, val name: String)

/** A title as every member knows it, whatever source each of them reads it from. */
@Serializable
data class CircleTitle(
    val type: ContentType,
    val title: String,
    val author: String? = null,
    val cover: String? = null,
    val sourceId: Long,
    val url: String,
) {
    val key: String get() = "${type.name}:${title.lowercase().filter(Char::isLetterOrDigit).ifEmpty { title.trim() }}"
}

fun Manga.toCircleTitle() = CircleTitle(
    type = contentType,
    title = title,
    author = author?.ifBlank { null },
    // A cover kept on this device can't be seen from another
    cover = thumbnailUrl?.takeIf { it.startsWith("http://") || it.startsWith("https://") },
    sourceId = source,
    url = url,
)

/** @param recipients ids of the members it is meant for, or none when it is for everyone. */
@Serializable
data class CircleShare(
    val title: CircleTitle,
    val note: String,
    val rating: Int? = null,
    val recipients: Set<String> = emptySet(),
    val sharedAt: Instant,
)

/**
 * @param chapter the last chapter read, or null before the first one and for titles without numbers.
 * @param percent how much of a book was read, whose chapters aren't counted.
 */
@Serializable
data class CircleReading(
    val title: CircleTitle,
    val status: CircleStatus,
    val chapter: Double? = null,
    val percent: Int? = null,
    val updatedAt: Instant,
)

@Serializable
enum class CircleStatus { Interested, Planned, Reading, Completed, Dropped }

/**
 * @param parentId the comment this one answers.
 * @param anchor the place it is about, or null when it is about the whole title.
 * @param opensAfterChapter keeps it closed to others until they have read this chapter.
 * @param opensOn keeps it closed to others until this moment.
 */
@Serializable
data class CircleComment(
    val id: String,
    val title: CircleTitle,
    val text: String,
    val parentId: String? = null,
    val anchor: CircleAnchor? = null,
    val opensAfterChapter: Double? = null,
    val opensOn: Instant? = null,
    val writtenAt: Instant,
)

/** @param progress how far into the chapter it is, counted as the reading progress of the chapter is. */
@Serializable
data class CircleAnchor(
    val chapterName: String,
    val chapterNumber: Double,
    val progress: Int,
    val text: TextSpot? = null,
    val page: PageSpot? = null,
) {
    val isWholeChapter: Boolean
        get() = text == null && page == null

    /** Characters [start] to [end] in the text of the file at [section] of a book. */
    @Serializable
    data class TextSpot(val section: Int, val start: Int, val end: Int, val quote: String)

    /** A point as a fraction of the page's picture, or the page as a whole without one. */
    @Serializable
    data class PageSpot(val index: Int, val x: Float? = null, val y: Float? = null)
}
