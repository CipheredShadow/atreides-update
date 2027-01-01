package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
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
    suspend fun join(name: String) = repository.createMine(name.trim())

    suspend fun rename(name: String) = repository.updateMine { it.copy(member = it.member.copy(name = name.trim())) }

    /** Takes the place of what the user said about the same title before. */
    suspend fun share(share: CircleShare) = repository.updateMine { page ->
        page.copy(shares = page.shares.filterNot { it.title.key == share.title.key } + share)
    }

    suspend fun unshare(key: String) = repository.updateMine { page ->
        page.copy(shares = page.shares.filterNot { it.title.key == key })
    }

    /** @param status null to take the title off the user's own list. */
    suspend fun setReading(title: CircleTitle, status: CircleStatus?, progress: CircleProgress) =
        repository.updateMine { page ->
            val others = page.readings.filterNot { it.title.key == title.key }
            val reading = status?.let {
                CircleReading(title, it, progress.lastReadChapter, progress.percent, Clock.System.now())
            }
            page.copy(readings = others + listOfNotNull(reading))
        }

    suspend fun comment(comment: CircleComment) = repository.updateMine { page ->
        page.copy(comments = page.comments + comment)
    }

    suspend fun deleteComment(id: String) = repository.updateMine { page ->
        page.copy(comments = page.comments.filterNot { it.id == id })
    }

    suspend fun setResolved(id: String, isResolved: Boolean) = repository.updateMine { page ->
        page.copy(resolved = if (isResolved) page.resolved + id else page.resolved - id)
    }
}
