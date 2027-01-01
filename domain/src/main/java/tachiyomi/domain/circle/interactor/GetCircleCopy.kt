package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.model.toCircleTitle
import tachiyomi.domain.manga.interactor.GetFavorites
import tachiyomi.domain.manga.interactor.GetMangaByUrlAndSourceId
import tachiyomi.domain.manga.model.Manga

/** Finds the user's own copy of a title, wherever they read it from. */
@Inject
class GetCircleCopy(
    private val getFavorites: GetFavorites,
    private val getMangaByUrlAndSourceId: GetMangaByUrlAndSourceId,
) {
    suspend fun await(title: CircleTitle): Manga? {
        val sameTitles = getFavorites.await().filter { it.toCircleTitle().key == title.key }
        return sameTitles.find { it.source == title.sourceId }
            ?: sameTitles.firstOrNull()
            ?: getMangaByUrlAndSourceId.await(title.url, title.sourceId)
    }
}
