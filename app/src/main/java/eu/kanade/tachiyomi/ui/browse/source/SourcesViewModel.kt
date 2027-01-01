package eu.kanade.tachiyomi.ui.browse.source

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.domain.source.interactor.GetEnabledSources
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.WhileSubscribed
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn
import logcat.LogPriority
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.source.model.NovelSourceIds
import tachiyomi.domain.source.model.Source
import tachiyomi.source.local.isFileBased
import kotlin.time.Duration.Companion.seconds

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class SourcesViewModel(
    getEnabledSources: GetEnabledSources,
) : ViewModel() {

    private val _events = Channel<Event>(Int.MAX_VALUE)
    val events = _events.receiveAsFlow()

    private val sources = getEnabledSources.subscribe()
        .catch {
            logcat(LogPriority.ERROR, it)
            _events.send(Event.FailedFetchingSources)
        }

    val state: StateFlow<State> = sources.map { sources ->
        val (books, online) = sources.filterNot { it.isUsedLast }
            .partition { it.isFileBased() }
        val (novels, manga) = online.partition { it.id in NovelSourceIds }
        State(
            isLoading = false,
            books = books,
            lastUsed = sources.find { it.isUsedLast && !it.isFileBased() },
            novels = novels,
            manga = manga,
        )
    }
        .flowOn(Dispatchers.IO)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5.seconds), State())

    sealed interface Event {
        data object FailedFetchingSources : Event
    }

    @Immutable
    data class State(
        val isLoading: Boolean = true,
        val books: List<Source> = emptyList(),
        val lastUsed: Source? = null,
        val novels: List<Source> = emptyList(),
        val manga: List<Source> = emptyList(),
    )
}
