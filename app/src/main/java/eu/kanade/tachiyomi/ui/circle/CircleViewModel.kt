package eu.kanade.tachiyomi.ui.circle

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.data.circle.CircleDevices
import eu.kanade.tachiyomi.data.circle.CircleException
import eu.kanade.tachiyomi.data.circle.CircleImport
import eu.kanade.tachiyomi.data.circle.CircleInvitation
import eu.kanade.tachiyomi.data.circle.CircleMembership
import eu.kanade.tachiyomi.data.circle.CircleSync
import eu.kanade.tachiyomi.data.circle.serverAddressOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.mapLatest
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.chapter.interactor.GetChaptersByMangaId
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.interactor.GetCircle
import tachiyomi.domain.circle.interactor.GetCircleCopy
import tachiyomi.domain.circle.interactor.UpdateCircleReadings
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.i18n.MR
import java.io.IOException

@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
@Inject
class CircleViewModel(
    @AppCoroutineScope private val appScope: CoroutineScope,
    getCircle: GetCircle,
    private val editCircle: EditCircle,
    private val updateReadings: UpdateCircleReadings,
    private val getCircleCopy: GetCircleCopy,
    private val getChaptersByMangaId: GetChaptersByMangaId,
    private val membership: CircleMembership,
    private val sync: CircleSync,
    private val import: CircleImport,
) : ViewModel() {

    val state: StateFlow<State>
        field = MutableStateFlow(State())

    private val eventChannel = Channel<Event>(Channel.BUFFERED)
    val events = eventChannel.receiveAsFlow()

    private val refreshes = MutableStateFlow(0)

    init {
        viewModelScope.launch {
            combine(membership.isJoined, getCircle.subscribe(), refreshes) { isJoined, circle, _ -> isJoined to circle }
                .mapLatest { (isJoined, circle) -> Triple(isJoined, circle, progressIn(circle)) }
                .collect { (isJoined, circle, progress) ->
                    val isNew = circle != null && state.value.circle == null
                    state.update {
                        it.copy(isLoading = false, isJoined = isJoined, circle = circle, progress = progress)
                    }
                    if (isNew) bringAlong()
                }
        }
        viewModelScope.launch {
            sync.status.collect { status -> state.update { it.copy(status = status) } }
        }
    }

    private suspend fun bringAlong() {
        import.goOn()
        val count = import.countOffered()
        state.update { it.copy(offeredCount = count) }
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
            import.goOn()
            refreshes.update { it + 1 }
        }
    }

    fun edit(block: suspend EditCircle.() -> Unit) {
        appScope.launch { editCircle.block() }
    }

    fun retry() = sync.retry()

    fun join(text: String, name: String) {
        val invitation = CircleInvitation.parse(text)
        if (invitation == null) tell(MR.strings.circle_invitation_invalid) else attempt { join(invitation, name) }
    }

    fun setUp(address: String, key: String, name: String) {
        val server = serverAddressOf(address)
        if (server == null) tell(MR.strings.circle_address_invalid) else attempt { setUp(server, key, name) }
    }

    fun answerOffer(isAccepted: Boolean) {
        state.update { it.copy(offeredCount = 0) }
        appScope.launch { if (isAccepted) import.accept() else import.decline() }
    }

    /** @param member whose next device it is for, or null to let someone new in. */
    fun invite(member: String? = null) = attempt {
        val invitation = invite(member)
        eventChannel.send(Event.SendInvitation(invitation.toString()))
        loadDevices()
    }

    fun openDevices() = attempt { loadDevices() }

    private suspend fun CircleMembership.loadDevices() {
        val devices = devices()
        state.update { it.copy(devices = devices) }
    }

    fun revokeInvite(id: String) = attempt {
        revokeInvite(id)
        loadDevices()
    }

    fun signOutDevice(id: String) = attempt {
        signOutDevice(id)
        loadDevices()
    }

    fun removeMember(id: String) = attempt { removeMember(id) }

    fun leave() = attempt { leave() }

    fun logOut() = attempt { logOut() }

    /** Goes on when the user leaves the page, as the server may have done its part already. */
    private fun attempt(block: suspend CircleMembership.() -> Unit) {
        if (state.value.isBusy) return
        state.update { it.copy(isBusy = true) }
        val _ = appScope.launch {
            try {
                membership.block()
            } catch (e: IOException) {
                logcat(LogPriority.INFO) { "The Circle's server didn't do it: ${e.message}" }
                tell(messageFor(e))
            } finally {
                state.update { it.copy(isBusy = false) }
            }
        }
    }

    private fun tell(message: StringResource) {
        val _ = eventChannel.trySend(Event.Message(message))
    }

    private fun messageFor(e: IOException): StringResource = when {
        e !is CircleException -> MR.strings.circle_no_answer
        e.code == "code_invalid" -> MR.strings.circle_code_invalid
        e.code == "circle_full" -> MR.strings.circle_full
        e.code == "already_set_up" -> MR.strings.circle_already_set_up
        e.code == "rate_limited" -> MR.strings.circle_wait
        e.code == "unauthorized" -> MR.strings.circle_signed_out
        else -> MR.strings.circle_failed
    }

    sealed interface Event {
        data class Message(val text: StringResource) : Event
        data class SendInvitation(val text: String) : Event
    }

    /**
     * @param circle null before the first time it was fetched.
     * @param offeredCount how much the user shared before the Circle had a server, which they can bring along.
     */
    @Immutable
    data class State(
        val isLoading: Boolean = true,
        val isJoined: Boolean = false,
        val isBusy: Boolean = false,
        val circle: Circle? = null,
        val status: CircleSync.Status = CircleSync.Status.Offline,
        val progress: Map<String, CircleProgress> = emptyMap(),
        val offeredCount: Int = 0,
        val devices: CircleDevices? = null,
    )
}
