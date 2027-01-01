package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
import kotlinx.coroutines.flow.first
import tachiyomi.domain.chapter.interactor.GetChaptersByMangaId
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.repository.CircleRepository
import tachiyomi.domain.circle.service.CircleProgress
import kotlin.time.Clock

/** Tells the Circle how far the user got in the titles they gave a status. */
@Inject
class UpdateCircleReadings(
    private val repository: CircleRepository,
    private val getCircleCopy: GetCircleCopy,
    private val getChaptersByMangaId: GetChaptersByMangaId,
) {
    suspend fun await() {
        val readings = repository.circle.first()?.mine?.readings ?: return
        val progress = readings.mapNotNull { reading ->
            val copy = getCircleCopy.await(reading.title) ?: return@mapNotNull null
            reading.title.key to CircleProgress(reading.title.type, getChaptersByMangaId.await(copy.id))
        }.toMap()
        repository.updateMine { page ->
            page.copy(readings = page.readings.map { it.catchUp(progress[it.title.key]) })
        }
    }

    private fun CircleReading.catchUp(progress: CircleProgress?): CircleReading {
        if (progress == null) return this
        val isBegun = progress.isStarted && (status == CircleStatus.Interested || status == CircleStatus.Planned)
        val current = copy(
            status = if (isBegun) CircleStatus.Reading else status,
            chapter = progress.lastReadChapter ?: chapter,
            percent = progress.percent ?: percent,
        )
        return if (current == this) this else current.copy(updatedAt = Clock.System.now())
    }
}
