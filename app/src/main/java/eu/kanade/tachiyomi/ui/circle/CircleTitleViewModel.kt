package eu.kanade.tachiyomi.ui.circle

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactory
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactoryKey
import eu.kanade.tachiyomi.source.isLocalOrStub
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.transformLatest
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.core.metro.AppCoroutineScope
import tachiyomi.domain.chapter.model.Chapter
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.interactor.GetCircle
import tachiyomi.domain.circle.interactor.GetCircleCopy
import tachiyomi.domain.circle.interactor.UpdateCircleReadings
import tachiyomi.domain.circle.model.CircleEntry
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleThread
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.domain.history.interactor.GetNextChapters
import tachiyomi.domain.manga.interactor.GetMangaWithChapters
import tachiyomi.domain.manga.interactor.NetworkToLocalManga
import tachiyomi.domain.manga.model.Manga
import tachiyomi.domain.source.service.SourceManager

@AssistedInject
class CircleTitleViewModel(
    @Assisted private val key: String,
    @AppCoroutineScope private val appScope: CoroutineScope,
    getCircle: GetCircle,
    private val editCircle: EditCircle,
    private val updateReadings: UpdateCircleReadings,
    private val getCircleCopy: GetCircleCopy,
    private val getMangaWithChapters: GetMangaWithChapters,
    private val getNextChapters: GetNextChapters,
    private val networkToLocalManga: NetworkToLocalManga,
    private val sourceManager: SourceManager,
) : ViewModel() {

    @AssistedFactory
    @ManualViewModelAssistedFactoryKey
    @ContributesIntoMap(AppScope::class)
    fun interface Factory : ManualViewModelAssistedFactory {
        fun create(@Assisted key: String): CircleTitleViewModel
    }

    val state: StateFlow<State>
        field = MutableStateFlow(State())

    /** Looked for again on every return, as the title can have been added to the library since. */
    private val searches = MutableStateFlow(0)

    init {
        viewModelScope.launch {
            getCircle.subscribe().collect { circle ->
                state.update {
                    it.copy(
                        isLoading = false,
                        mineId = circle?.mine?.member?.id.orEmpty(),
                        members = circle?.members.orEmpty(),
                        entry = circle?.entry(key),
                        threads = circle?.threadsOf(key).orEmpty(),
                    )
                }
            }
        }
        viewModelScope.launch {
            combine(
                state.map {
                    it.entry?.title
                }.filterNotNull().distinctUntilChanged(),
                searches,
            ) { title, _ -> title }
                .transformLatest { title -> emitAll(subscribeToCopy(title)) }
                .collect { (copy, progress) ->
                    state.update { it.copy(hasLookedForCopy = true, copy = copy, progress = progress) }
                }
        }
    }

    private suspend fun subscribeToCopy(title: CircleTitle): Flow<Pair<Manga?, CircleProgress>> {
        val found = getCircleCopy.await(title) ?: return flowOf(null to CircleProgress.None)
        return getMangaWithChapters.subscribe(found.id)
            .map { (manga, chapters) -> manga to CircleProgress(title.type, chapters) }
    }

    fun refresh() {
        searches.update { it + 1 }
        viewModelScope.launch { updateReadings.await() }
    }

    fun edit(block: suspend EditCircle.() -> Unit) {
        appScope.launch { editCircle.block() }
    }

    fun setStatus(status: CircleStatus?) {
        val current = state.value
        val title = current.entry?.title ?: return
        edit { setReading(title, status, current.progress) }
    }

    /** Where the user left off, or the last chapter once all are read. */
    suspend fun getChapterToRead(): Chapter? {
        val copy = state.value.copy ?: return null
        return getNextChapters.await(copy.id).firstOrNull()
            ?: getNextChapters.await(copy.id, onlyUnread = false).lastOrNull()
    }

    /** @return the title on the source a friend reads it from, or null when that source isn't here. */
    suspend fun findOnSource(): Long? {
        val title = state.value.entry?.title ?: return null
        val source = sourceManager.get(title.sourceId)?.takeUnless { it.isLocalOrStub() } ?: return null
        val manga = Manga.create().copy(
            source = source.id,
            url = title.url,
            title = title.title,
            author = title.author,
            thumbnailUrl = title.cover,
            contentType = title.type,
        )
        return networkToLocalManga(manga).id
    }

    @Immutable
    data class State(
        val isLoading: Boolean = true,
        val mineId: String = "",
        val members: List<CircleMember> = emptyList(),
        val entry: CircleEntry? = null,
        val threads: List<CircleThread> = emptyList(),
        val hasLookedForCopy: Boolean = false,
        val copy: Manga? = null,
        val progress: CircleProgress = CircleProgress.None,
    )
}
