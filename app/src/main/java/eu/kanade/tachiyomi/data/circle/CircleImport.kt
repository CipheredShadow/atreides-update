package eu.kanade.tachiyomi.data.circle

import android.content.Context
import dev.zacsweers.metro.Inject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import logcat.LogPriority
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.core.common.util.system.logcat
import tachiyomi.data.circle.CircleStorage
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.repository.CircleRepository
import java.io.File
import java.io.IOException
import java.util.UUID

/** What the user shared while friends still sent each other files. */
@Serializable
data class OldCirclePage(
    val shares: List<CircleShare> = emptyList(),
    val readings: List<CircleReading> = emptyList(),
    val comments: List<CircleComment> = emptyList(),
    /** Ids of the comments, by anyone, the user marked as settled. */
    val resolved: Set<String> = emptySet(),
) {
    val size: Int get() = shares.size + readings.size + comments.size

    /**
     * What [circle] lacks of this page. Only what the user wrote is in it: friends bring their own along.
     *
     * @param ids the only comments to look at, or null the first time.
     * @return also the ids of comments about something a friend hasn't brought along yet.
     */
    fun changesFor(circle: Circle, ids: Set<String>? = null): Pair<List<CircleChange>, Set<String>> {
        val known = circle.pages.flatMapTo(mutableSetOf()) { page -> page.comments.map { it.id } }
        val (ready, early) = comments
            .filter { it.id !in known && it.isValid && (ids == null || it.id in ids) }
            .partition { comment ->
                comment.parentId == null || comment.parentId in known ||
                    comments.any { it.id == comment.parentId && it.isValid }
            }
        val present = known + ready.map { it.id }
        val (settled, unknown) = resolved.filter { ids == null || it in ids }.partition { it in present }
        val changes = buildList {
            if (ids == null) {
                val sharedKeys = circle.mine.shares.map { it.title.key }
                val readingKeys = circle.mine.readings.map { it.title.key }
                // The friends it was for had other ids then
                shares.filter { it.title.key !in sharedKeys }
                    .mapTo(this) { CircleChange.Share(it.copy(recipients = emptySet())) }
                readings.filter { it.title.key !in readingKeys }.mapTo(this) { CircleChange.SetReading(it) }
            }
            // An answer is only taken after what it answers
            ready.sortedBy { it.parentId != null }.mapTo(this) { CircleChange.Comment(it) }
            settled.filter { it !in circle.resolved }.mapTo(this) { CircleChange.Resolve(it, isResolved = true) }
        }
        return changes to (early.map { it.id } + unknown).toSet()
    }

    private val CircleComment.isValid: Boolean
        get() = try {
            UUID.fromString(id).toString() == id
        } catch (_: IllegalArgumentException) {
            false
        }

    companion object {
        private val json = Json {
            ignoreUnknownKeys = true
            coerceInputValues = true
        }

        /** @throws SerializationException when [text] isn't the page of a member. */
        fun decode(text: String): OldCirclePage = json.decodeFromString(text)
    }
}

/** Brings along what the user shared before the Circle had a server. The old files are only read, never changed. */
@Inject
class CircleImport(
    private val context: Context,
    private val repository: CircleRepository,
    private val storage: CircleStorage,
    private val preferenceStore: PreferenceStore,
) {
    /** What the user decided for the Circle on [server]. Another Circle has other people, so it is asked again there. */
    private inner class Decision(server: String) {
        val isAnswered = preferenceStore.getBoolean(Preference.appStateKey("circle_import_answered_$server"), false)
        val waiting =
            preferenceStore.getStringSet(Preference.appStateKey("circle_import_waiting_$server"), emptySet())
    }

    private suspend fun decision(): Decision? = storage.account.first()?.let { Decision(it.server) }

    /** @return how much there is to bring along, or 0 when there is nothing or the user has decided already. */
    suspend fun countOffered(): Int {
        val decision = decision() ?: return 0
        return if (decision.isAnswered.get()) 0 else read()?.size ?: 0
    }

    suspend fun decline() {
        decision()?.isAnswered?.set(true)
    }

    suspend fun accept() {
        val decision = decision() ?: return
        if (!decision.isAnswered.get()) run(decision, ids = null)
    }

    /** Brings along answers to what friends have brought along since. */
    suspend fun goOn() {
        val decision = decision() ?: return
        val ids = decision.waiting.get()
        if (ids.isNotEmpty()) run(decision, ids)
    }

    private suspend fun run(decision: Decision, ids: Set<String>?) {
        val page = read() ?: return
        val circle = repository.circle.first() ?: return
        val (changes, early) = page.changesFor(circle, ids)
        repository.apply(changes)
        decision.waiting.set(early)
        decision.isAnswered.set(true)
    }

    private suspend fun read(): OldCirclePage? = withContext(Dispatchers.IO) {
        val file = File(context.filesDir, "circle/mine.json")
        try {
            if (file.exists()) OldCirclePage.decode(file.readText()) else null
        } catch (e: IOException) {
            logcat(LogPriority.ERROR, e)
            null
        } catch (e: SerializationException) {
            logcat(LogPriority.ERROR) { "Can't read the old Circle file: ${e::class.simpleName}" }
            null
        }
    }
}
