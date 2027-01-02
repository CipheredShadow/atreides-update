package tachiyomi.data.circle

import kotlinx.serialization.Serializable
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.model.MAX_CIRCLE_TEXT
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.domain.source.model.BookSourceIds
import kotlin.time.Instant

// What records hold, as the server wants it. It refuses what is longer than here.

private const val LOCAL_SOURCE_ID = 0L

@Serializable
internal data class MemberBody(val name: String, val isOwner: Boolean = false, val isActive: Boolean = true)

/** What a member may say about themselves. */
@Serializable
internal data class NameBody(val name: String)

/** @param sourceId text, as JSON numbers can't hold it exactly. */
@Serializable
internal data class TitleBody(
    val type: ContentType,
    val title: String,
    val author: String? = null,
    val cover: String? = null,
    val sourceId: String,
    val url: String,
) {
    fun toTitle() = CircleTitle(type, title, author, cover, sourceId.toLong(), url)

    companion object {
        fun of(title: CircleTitle) = TitleBody(
            type = title.type,
            title = title.title.take(500),
            author = title.author?.take(500),
            cover = title.cover?.takeIf { it.length <= 2000 },
            sourceId = title.sourceId.toString(),
            // For what is kept on a device or in the user's Dropbox it says where, which is nobody else's business
            url = if (title.sourceId == LOCAL_SOURCE_ID || title.sourceId in BookSourceIds.all) "" else title.url,
        )
    }
}

@Serializable
internal data class ShareBody(
    val title: TitleBody,
    val note: String,
    val rating: Int? = null,
    val recipients: List<String>? = null,
    val sharedAt: Long,
) {
    fun toShare() = CircleShare(
        title = title.toTitle(),
        note = note,
        rating = rating,
        recipients = recipients.orEmpty().toSet(),
        sharedAt = Instant.fromEpochMilliseconds(sharedAt),
    )

    companion object {
        fun of(share: CircleShare) = ShareBody(
            title = TitleBody.of(share.title),
            note = share.note.take(MAX_CIRCLE_TEXT),
            rating = share.rating,
            recipients = share.recipients.toList().ifEmpty { null },
            sharedAt = share.sharedAt.toEpochMilliseconds(),
        )
    }
}

@Serializable
internal data class ReadingBody(
    val title: TitleBody,
    val status: CircleStatus,
    val chapter: Double? = null,
    val percent: Int? = null,
    val updatedAt: Long,
) {
    fun toReading() = CircleReading(
        title = title.toTitle(),
        status = status,
        chapter = chapter,
        percent = percent,
        updatedAt = Instant.fromEpochMilliseconds(updatedAt),
    )

    companion object {
        fun of(reading: CircleReading) = ReadingBody(
            title = TitleBody.of(reading.title),
            status = reading.status,
            chapter = reading.chapter,
            percent = reading.percent,
            updatedAt = reading.updatedAt.toEpochMilliseconds(),
        )
    }
}

/** @param text empty while the comment is still closed. */
@Serializable
internal data class CommentBody(
    val title: TitleBody,
    val text: String,
    val parentId: String? = null,
    val anchor: CircleAnchor? = null,
    val opensAfterChapter: Double? = null,
    val opensOn: Long? = null,
    val writtenAt: Long,
) {
    fun toComment(id: String) = CircleComment(
        id = id,
        title = title.toTitle(),
        text = text,
        parentId = parentId,
        anchor = anchor,
        opensAfterChapter = opensAfterChapter,
        opensOn = opensOn?.let(Instant::fromEpochMilliseconds),
        writtenAt = Instant.fromEpochMilliseconds(writtenAt),
    )

    companion object {
        fun of(comment: CircleComment) = CommentBody(
            title = TitleBody.of(comment.title),
            text = comment.text.take(MAX_CIRCLE_TEXT),
            parentId = comment.parentId,
            anchor = comment.anchor?.let { anchor ->
                // The file of a book is its only chapter, and is named as the user named it
                val isFile = comment.title.sourceId == BookSourceIds.DEVICE ||
                    comment.title.sourceId == BookSourceIds.DROPBOX
                anchor.copy(
                    chapterName = if (isFile) "" else anchor.chapterName.take(500),
                    text = anchor.text?.let { it.copy(quote = it.quote.take(1000)) },
                )
            },
            opensAfterChapter = comment.opensAfterChapter,
            opensOn = comment.opensOn?.toEpochMilliseconds(),
            writtenAt = comment.writtenAt.toEpochMilliseconds(),
        )
    }
}

@Serializable
internal data class ResolvedBody(val target: String, val isResolved: Boolean)
