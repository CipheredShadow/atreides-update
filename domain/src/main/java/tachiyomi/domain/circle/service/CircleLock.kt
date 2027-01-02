package tachiyomi.domain.circle.service

import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleThread
import kotlin.time.Instant

/** Why a conversation is still closed to the reader. */
sealed interface CircleLock {
    data class UntilDate(val date: Instant) : CircleLock

    data class AfterChapter(val chapter: Double) : CircleLock

    /** The reader hasn't got to the place it is about. */
    data class AtPlace(val anchor: CircleAnchor) : CircleLock
}

/** @param isAtPlace whether the place it is about is on screen, which makes having read up to it beside the point. */
fun CircleThread.lockFor(progress: CircleProgress, now: Instant, isAtPlace: Boolean = false): CircleLock? {
    if (isMine) return null
    val opensAfterChapter = comment.value.opensAfterChapter
    val opensOn = comment.value.opensOn
    val anchor = comment.value.anchor
    return when {
        opensOn != null && (now < opensOn || comment.value.isWithheld) -> CircleLock.UntilDate(opensOn)
        opensAfterChapter != null && !progress.hasRead(opensAfterChapter) -> CircleLock.AfterChapter(opensAfterChapter)
        anchor != null && (!isAtPlace || anchor.isWholeChapter) && !progress.hasReached(
            anchor,
        ) -> CircleLock.AtPlace(anchor)
        else -> null
    }
}
