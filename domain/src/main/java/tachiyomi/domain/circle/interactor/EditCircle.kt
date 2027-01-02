package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.repository.CircleRepository
import tachiyomi.domain.circle.service.CircleProgress
import kotlin.time.Clock

/** Changes what the user shares with the Circle. */
@Inject
class EditCircle(
    private val repository: CircleRepository,
) {
    suspend fun rename(name: String) = apply(CircleChange.Rename(name.trim()))

    suspend fun share(share: CircleShare) = apply(CircleChange.Share(share))

    suspend fun unshare(key: String) = apply(CircleChange.Unshare(key))

    /** @param status null to take the title off the user's own list. */
    suspend fun setReading(title: CircleTitle, status: CircleStatus?, progress: CircleProgress) = apply(
        if (status == null) {
            CircleChange.RemoveReading(title.key)
        } else {
            CircleChange.SetReading(
                CircleReading(title, status, progress.lastReadChapter, progress.percent, Clock.System.now()),
            )
        },
    )

    suspend fun comment(comment: CircleComment) = apply(CircleChange.Comment(comment))

    suspend fun deleteComment(id: String) = apply(CircleChange.DeleteComment(id))

    suspend fun setResolved(id: String, isResolved: Boolean) = apply(CircleChange.Resolve(id, isResolved))

    private suspend fun apply(change: CircleChange) = repository.apply(listOf(change))
}
