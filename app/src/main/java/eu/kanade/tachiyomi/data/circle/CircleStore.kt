package eu.kanade.tachiyomi.data.circle

import android.content.Context
import android.util.AtomicFile
import androidx.core.util.writeText
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.repository.CircleRepository
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlin.time.Clock
import kotlin.time.Duration.Companion.milliseconds

/**
 * Keeps the page of every member in a file of its own, named after its member. Sharing them some other way than by
 * hand only takes carrying these files between devices.
 */
@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class CircleStore(
    private val context: Context,
    @AppCoroutineScope scope: CoroutineScope,
) : CircleRepository {

    private val directory by lazy { File(context.filesDir, "circle").apply { val _ = mkdirs() } }
    private val mineFile by lazy { AtomicFile(File(directory, "mine.json")) }
    private val friendsDirectory by lazy { File(directory, "friends").apply { val _ = mkdirs() } }

    private val mutex = Mutex()

    /** Null until the files were read. */
    private val saved = MutableStateFlow<Saved?>(null)

    override val circle: Flow<Circle?> = saved.filterNotNull().map { it.circle }

    init {
        scope.launch(Dispatchers.IO) {
            val mine = mineFile.takeIf { it.baseFile.exists() }?.let(::read)
            val friends = friendsDirectory.listFiles().orEmpty()
                .filter { it.extension == "json" }
                .mapNotNull { read(AtomicFile(it)) }
            saved.value = Saved(mine, friends)
        }
    }

    private fun read(file: AtomicFile): CirclePage? = try {
        CirclePageFile.decode(file.readFully().decodeToString())
    } catch (e: IOException) {
        logcat(LogPriority.ERROR, e)
        null
    } catch (e: SerializationException) {
        logcat(LogPriority.ERROR, e)
        // Moved out of the way, as joining again would otherwise write over what can perhaps still be saved
        val _ = file.baseFile.renameTo(File(file.baseFile.path + ".damaged"))
        null
    }

    private suspend fun write(change: (Saved) -> Saved) = withContext(Dispatchers.IO) {
        mutex.withLock {
            val before = saved.filterNotNull().first()
            val after = change(before)
            if (after.mine != null && after.mine != before.mine) {
                mineFile.writeText(CirclePageFile.encode(after.mine))
            }
            (after.friends - before.friends.toSet()).forEach {
                fileOf(it.member.id).writeText(CirclePageFile.encode(it))
            }
            val remaining = after.friends.mapTo(mutableSetOf()) { it.member.id }
            before.friends.filter { it.member.id !in remaining }.forEach { fileOf(it.member.id).delete() }
            saved.value = after
        }
    }

    /** The id comes from someone else's file, so it has to be a plain id before it names a file here. */
    private fun fileOf(memberId: String) = AtomicFile(File(friendsDirectory, "${UUID.fromString(memberId)}.json"))

    override suspend fun createMine(name: String) = write { before ->
        if (before.mine != null) return@write before
        val member = CircleMember(id = UUID.randomUUID().toString(), name = name)
        before.copy(mine = CirclePage(member, updatedAt = Clock.System.now()))
    }

    override suspend fun updateMine(change: (CirclePage) -> CirclePage) = write { before ->
        val mine = before.mine ?: return@write before
        val changed = change(mine)
        if (changed == mine) return@write before
        // Friends only take a page that is newer, which a clock that was set back mustn't get in the way of
        val updatedAt = maxOf(Clock.System.now(), mine.updatedAt + 1.milliseconds)
        before.copy(mine = changed.copy(updatedAt = updatedAt))
    }

    override suspend fun savePage(page: CirclePage) = write { before ->
        before.copy(friends = before.friends.filterNot { it.member.id == page.member.id } + page)
    }

    override suspend fun removePage(memberId: String) = write { before ->
        before.copy(friends = before.friends.filterNot { it.member.id == memberId })
    }

    private data class Saved(val mine: CirclePage?, val friends: List<CirclePage>) {
        val circle: Circle? = mine?.let { Circle(it, friends.sortedBy { friend -> friend.member.name.lowercase() }) }
    }
}
