package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
import kotlinx.coroutines.flow.first
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.repository.CircleRepository

/** Lets members into the Circle, and keeps what they share up to date. */
@Inject
class ExchangeCirclePages(
    private val repository: CircleRepository,
) {
    suspend fun check(page: CirclePage): Result {
        val circle = repository.circle.first() ?: return Result.NotJoined
        if (page.member.id == circle.mine.member.id) return Result.Mine
        val known = circle.friends.find { it.member.id == page.member.id } ?: return Result.NewMember
        return if (page.updatedAt > known.updatedAt) Result.Newer else Result.NothingNew
    }

    /** Checked again, since the page may have been replaced since the user was asked about it. */
    suspend fun accept(page: CirclePage) {
        when (check(page)) {
            Result.NewMember, Result.Newer -> repository.savePage(page)
            Result.NothingNew, Result.Mine, Result.NotJoined -> Unit
        }
    }

    suspend fun remove(memberId: String) = repository.removePage(memberId)

    enum class Result { NewMember, Newer, NothingNew, Mine, NotJoined }
}
