package eu.kanade.tachiyomi.ui.circle

import android.graphics.PointF
import androidx.compose.runtime.Immutable
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.CreationExtras
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metrox.viewmodel.ViewModelAssistedFactory
import dev.zacsweers.metrox.viewmodel.ViewModelAssistedFactoryKey
import eu.kanade.tachiyomi.ui.reader.PageProgress
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.core.metro.AppCoroutineScope
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.interactor.GetCircle
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleThread
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.model.toCircleTitle
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.domain.manga.interactor.GetMangaWithChapters

/** What friends wrote in the title being read, for a reader that was opened through the Circle. */
@AssistedInject
class CircleReaderViewModel(
    @Assisted savedState: SavedStateHandle,
    @AppCoroutineScope private val appScope: CoroutineScope,
    private val getCircle: GetCircle,
    private val editCircle: EditCircle,
    private val getMangaWithChapters: GetMangaWithChapters,
) : ViewModel() {

    @AssistedFactory
    @ViewModelAssistedFactoryKey(CircleReaderViewModel::class)
    @ContributesIntoMap(AppScope::class)
    fun interface Factory : ViewModelAssistedFactory {
        override fun create(extras: CreationExtras): CircleReaderViewModel = create(extras.createSavedStateHandle())

        fun create(@Assisted savedState: SavedStateHandle): CircleReaderViewModel
    }

    val state: StateFlow<State>
        field = MutableStateFlow(State(isOn = savedState[CircleReader.IS_ON] ?: false))

    init {
        val mangaId = savedState.get<Long>("manga")
        if (state.value.isOn && mangaId != null) {
            viewModelScope.launch {
                combine(
                    getCircle.subscribe(),
                    getMangaWithChapters.subscribe(mangaId),
                ) { circle, (manga, chapters) ->
                    val title = manga.toCircleTitle()
                    state.update {
                        it.copy(
                            title = title,
                            mineId = circle?.mine?.member?.id.orEmpty(),
                            progress = CircleProgress(title.type, chapters),
                            threads = circle?.threadsOf(title.key).orEmpty()
                                .filter { thread -> thread.comment.value.anchor != null },
                        )
                    }
                }.collect()
            }
        }
    }

    fun show(sheet: Sheet?) {
        state.update { it.copy(sheet = sheet) }
    }

    /** Starts a comment on a place in the chapter, or on the chapter itself when no place is given. */
    fun compose(
        chapterId: Long,
        progress: Int = 0,
        text: CircleAnchor.TextSpot? = null,
        page: CircleAnchor.PageSpot? = null,
    ) {
        val chapter = state.value.progress.chapters.find { it.id == chapterId } ?: return
        show(Sheet.Compose(CircleAnchor(chapter.name, chapter.chapterNumber, progress, text, page)))
    }

    /** @param point where on the page, as a fraction of its picture, or null for the page as a whole. */
    fun composeOnPage(place: Sheet.Place, point: PointF? = null) {
        val page = place.page ?: return
        val isText = state.value.progress.type.isText
        compose(
            chapterId = place.chapterId,
            progress = if (isText) PageProgress.progressOf(page, place.pageCount) else page,
            page = CircleAnchor.PageSpot(page, point?.x, point?.y),
        )
    }

    fun edit(block: suspend EditCircle.() -> Unit) {
        // Closing the reader right after writing mustn't lose what was written
        appScope.launch { editCircle.block() }
    }

    sealed interface Sheet {
        /** What was written on the chapter, or only on one page of it and on the chapter as a whole. */
        data class Place(val chapterId: Long, val page: Int? = null, val pageCount: Int = 0) : Sheet

        data class Single(val threadId: String) : Sheet

        data class Compose(val anchor: CircleAnchor) : Sheet
    }

    @Immutable
    data class State(
        val isOn: Boolean = false,
        val title: CircleTitle? = null,
        val mineId: String = "",
        val progress: CircleProgress = CircleProgress.None,
        val threads: List<CircleThread> = emptyList(),
        val sheet: Sheet? = null,
    ) {
        private val chapterIds: Map<String, Set<Long>> = threads.associate { thread ->
            val chapters = thread.comment.value.anchor?.let(progress::chaptersAt).orEmpty()
            thread.id to chapters.mapTo(mutableSetOf()) { it.id }
        }

        val pins: PagePins = PagePins(
            threads.filterNot { it.isResolved }.flatMap { thread ->
                val spot = thread.comment.value.anchor?.page ?: return@flatMap emptyList()
                chapterIds[thread.id].orEmpty().map { (it to spot.index) to spot }
            }.groupBy({ it.first }, { it.second }),
        )

        fun threadsAt(place: Sheet.Place): List<CircleThread> = threads.filter { thread ->
            val anchor = thread.comment.value.anchor
            place.chapterId in chapterIds[thread.id].orEmpty() &&
                (place.page == null || anchor?.page == null || anchor.page?.index == place.page)
        }
    }
}

/** Where friends wrote something on the pages of a chapter, by the id of the chapter and the index of the page. */
data class PagePins(private val spots: Map<Pair<Long, Int>, List<CircleAnchor.PageSpot>> = emptyMap()) {
    fun on(chapterId: Long, page: Int): List<CircleAnchor.PageSpot> = spots[chapterId to page].orEmpty()
}
