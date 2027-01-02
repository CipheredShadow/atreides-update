package tachiyomi.data.circle

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import java.security.MessageDigest
import java.util.UUID

/** Puts the records together as the pages of the members, with what the user did since on top. */
internal fun circleOf(memberId: String, records: List<CircleRecord>, ops: List<WaitingOp>): Circle? {
    val waiting = ops.associateBy { it.op.id }
    val current = overlay(memberId, records, ops)
    val members = current.ofKind<MemberBody>(CircleKind.MEMBER)
        .map { (record, body) -> CircleMember(record.id, body.name, body.isOwner, body.isActive) }
    if (members.none { it.id == memberId }) return null

    val shares = current.ofKind<ShareBody>(CircleKind.SHARE).groupBy({ it.first.author }, { it.second.toShare() })
    val readings = current.ofKind<ReadingBody>(CircleKind.READING)
        .groupBy({ it.first.author }, { it.second.toReading() })
    val comments = current.ofKind<CommentBody>(CircleKind.COMMENT).groupBy({ it.first.author }) { (record, body) ->
        val op = waiting[record.id]
        body.toComment(record.id).copy(
            audience = record.audience.orEmpty().toSet(),
            isWithheld = record.closed,
            delivery = when {
                op == null -> CircleComment.Delivery.Sent
                op.refusal == null -> CircleComment.Delivery.Waiting
                else -> CircleComment.Delivery.Refused
            },
        )
    }
    val pages = members.map { member ->
        CirclePage(
            member = member,
            shares = shares[member.id].orEmpty(),
            readings = readings[member.id].orEmpty(),
            comments = comments[member.id].orEmpty(),
        )
    }
    val (mine, friends) = pages.partition { it.member.id == memberId }
    return Circle(
        mine = mine.single(),
        // Whoever left stays for what they wrote
        friends = friends
            .filter { it.member.isActive || it.shares.isNotEmpty() || it.comments.isNotEmpty() }
            .sortedBy { it.member.name.lowercase() },
        resolved = current.ofKind<ResolvedBody>(CircleKind.RESOLVED)
            .mapNotNullTo(mutableSetOf()) { (_, body) -> body.target.takeIf { body.isResolved } },
    )
}

private fun overlay(memberId: String, records: List<CircleRecord>, ops: List<WaitingOp>): Collection<CircleRecord> {
    val current = records.associateByTo(linkedMapOf()) { it.id }
    ops.forEach { (op, refusal) ->
        val before = current[op.id]
        val body = op.body
        when {
            op.type == CircleOp.Type.Delete -> current.remove(op.id)
            body == null || (refusal != null && before != null) -> Unit
            else -> current[op.id] = CircleRecord(
                id = op.id,
                kind = op.kind,
                author = before?.author ?: memberId,
                rev = before?.rev ?: 0,
                audience = before?.audience ?: op.audience,
                // Who owns the Circle isn't for its members to say, so their name comes without it
                body = if (op.kind == CircleKind.MEMBER) JsonObject(before?.body.orEmpty() + body) else body,
            )
        }
    }
    return current.values
}

/** Leaves out what a newer version of the app wrote in a way this one can't read. */
private inline fun <reified T> Collection<CircleRecord>.ofKind(kind: String): List<Pair<CircleRecord, T>> =
    filter { it.kind == kind }.mapNotNull { record ->
        try {
            record.body?.let { record to CircleJson.decodeFromJsonElement<T>(it) }
        } catch (_: SerializationException) {
            null
        }
    }

internal fun CircleChange.toOp(memberId: String): CircleOp = when (this) {
    is CircleChange.Rename -> put(CircleKind.MEMBER, memberId, NameBody(name))
    is CircleChange.Share ->
        put(CircleKind.SHARE, shareId(memberId, share.title.key), ShareBody.of(share))
    is CircleChange.Unshare -> delete(CircleKind.SHARE, shareId(memberId, titleKey))
    is CircleChange.SetReading ->
        put(CircleKind.READING, readingId(memberId, reading.title.key), ReadingBody.of(reading))
    is CircleChange.RemoveReading -> delete(CircleKind.READING, readingId(memberId, titleKey))
    is CircleChange.Comment -> put(
        kind = CircleKind.COMMENT,
        id = comment.id,
        body = CommentBody.of(comment),
        // An answer is seen by whoever sees what it answers
        audience = comment.audience.toList().takeIf { it.isNotEmpty() && comment.parentId == null },
    )
    is CircleChange.DeleteComment -> delete(CircleKind.COMMENT, id)
    is CircleChange.Resolve ->
        put(CircleKind.RESOLVED, "resolved/$commentId", ResolvedBody(commentId, isResolved))
}

private inline fun <reified T> put(kind: String, id: String, body: T, audience: List<String>? = null) = CircleOp(
    op = UUID.randomUUID().toString(),
    type = CircleOp.Type.Put,
    kind = kind,
    id = id,
    rev = 0,
    body = CircleJson.encodeToJsonElement(body).jsonObject,
    audience = audience,
)

private fun delete(kind: String, id: String) =
    CircleOp(op = UUID.randomUUID().toString(), type = CircleOp.Type.Delete, kind = kind, id = id)

private fun shareId(memberId: String, titleKey: String) = "share/$memberId/${hash(titleKey)}"

private fun readingId(memberId: String, titleKey: String) = "reading/$memberId/${hash(titleKey)}"

private fun hash(titleKey: String): String =
    MessageDigest.getInstance("SHA-256").digest(titleKey.encodeToByteArray()).toHexString()
