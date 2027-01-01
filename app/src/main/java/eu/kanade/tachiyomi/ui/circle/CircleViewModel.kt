package eu.kanade.tachiyomi.ui.circle

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.data.circle.CirclePageFile
import eu.kanade.tachiyomi.util.storage.DiskUtil
import eu.kanade.tachiyomi.util.storage.getUriCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.mapLatest
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.chapter.interactor.GetChaptersByMangaId
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.interactor.ExchangeCirclePages
import tachiyomi.domain.circle.interactor.GetCircle
import tachiyomi.domain.circle.interactor.GetCircleCopy
import tachiyomi.domain.circle.interactor.UpdateCircleReadings
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.i18n.MR
import java.io.File
import java.io.IOException

@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
@Inject
class CircleViewModel(
    private val context: Context,
    @AppCoroutineScope private val appScope: CoroutineScope,
    private val getCircle: GetCircle,
    private val editCircle: EditCircle,
    private val exchangePages: ExchangeCirclePages,
    private val updateReadings: UpdateCircleReadings,
    private val getCircleCopy: GetCircleCopy,
    private val getChaptersByMangaId: GetChaptersByMangaId,
) : ViewModel() {

    val state: StateFlow<State>
        field = MutableStateFlow(State())

    private val eventChannel = Channel<Event>(Channel.BUFFERED)
    val events = eventChannel.receiveAsFlow()

    private val refreshes = MutableStateFlow(0)

    init {
        viewModelScope.launch {
            combine(getCircle.subscribe(), refreshes) { circle, _ -> circle }
                .mapLatest { circle -> circle to progressIn(circle) }
                .collect { (circle, progress) ->
                    state.update { it.copy(isLoading = false, circle = circle, progress = progress) }
                }
        }
    }

    /** What was written on a title stays closed up to where the user has read their copy. */
    private suspend fun progressIn(circle: Circle?): Map<String, CircleProgress> =
        circle?.threads.orEmpty().map { it.comment.value.title }.distinctBy { it.key }.mapNotNull { title ->
            val copy = getCircleCopy.await(title) ?: return@mapNotNull null
            title.key to CircleProgress(title.type, getChaptersByMangaId.await(copy.id))
        }.toMap()

    /** Catches up with what was read since. */
    fun refresh() {
        viewModelScope.launch {
            updateReadings.await()
            refreshes.update { it + 1 }
        }
    }

    fun edit(block: suspend EditCircle.() -> Unit) {
        appScope.launch { editCircle.block() }
    }

    fun sendPage() {
        viewModelScope.launch {
            updateReadings.await()
            val page = getCircle.await()?.mine ?: return@launch
            val uri = withContext(Dispatchers.IO) {
                val directory = File(context.cacheDir, "circle").apply { val _ = mkdirs() }
                val name = DiskUtil.buildValidFilename("Circle - ${page.member.name}")
                File(directory, "$name.json")
                    .apply { writeText(CirclePageFile.encode(page)) }
                    .getUriCompat(context)
            }
            eventChannel.send(Event.SendPage(uri))
        }
    }

    fun readPage(uri: Uri) {
        viewModelScope.launch {
            val page = withContext(Dispatchers.IO) { decode(uri) }
            if (page == null) {
                eventChannel.send(Event.Message(MR.strings.circle_page_invalid))
                return@launch
            }
            when (exchangePages.check(page)) {
                ExchangeCirclePages.Result.NewMember -> state.update { it.copy(newPage = page) }
                ExchangeCirclePages.Result.Newer -> {
                    exchangePages.accept(page)
                    eventChannel.send(Event.Message(MR.strings.circle_page_updated, page.member.name))
                }
                ExchangeCirclePages.Result.NothingNew ->
                    eventChannel.send(Event.Message(MR.strings.circle_page_nothing_new, page.member.name))
                ExchangeCirclePages.Result.Mine -> eventChannel.send(Event.Message(MR.strings.circle_page_mine))
                ExchangeCirclePages.Result.NotJoined -> Unit
            }
        }
    }

    private fun decode(uri: Uri): CirclePage? = try {
        val bytes = context.contentResolver.openInputStream(uri)?.use { stream ->
            val buffer = ByteArray(CirclePageFile.MAX_BYTES + 1)
            var size = 0
            while (size < buffer.size) {
                val count = stream.read(buffer, size, buffer.size - size)
                if (count < 0) break
                size += count
            }
            buffer.copyOf(size)
        }
        bytes?.takeIf { it.size <= CirclePageFile.MAX_BYTES }?.let { CirclePageFile.decode(it.decodeToString()) }
    } catch (e: IOException) {
        logcat(LogPriority.WARN, e)
        null
    } catch (e: SerializationException) {
        logcat(LogPriority.WARN, e)
        null
    }

    fun answerNewPage(isWelcome: Boolean) {
        val page = state.value.newPage ?: return
        state.update { it.copy(newPage = null) }
        if (isWelcome) appScope.launch { exchangePages.accept(page) }
    }

    fun removeMember(id: String) {
        appScope.launch { exchangePages.remove(id) }
    }

    sealed interface Event {
        data class Message(val text: StringResource, val name: String? = null) : Event

        data class SendPage(val uri: Uri) : Event
    }

    @Immutable
    data class State(
        val isLoading: Boolean = true,
        val circle: Circle? = null,
        val progress: Map<String, CircleProgress> = emptyMap(),
        /** From someone who isn't in the Circle yet, which the user has to agree to. */
        val newPage: CirclePage? = null,
    )
}
