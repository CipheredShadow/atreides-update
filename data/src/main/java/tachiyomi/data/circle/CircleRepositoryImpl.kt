package tachiyomi.data.circle

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleChange
import tachiyomi.domain.circle.repository.CircleRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class CircleRepositoryImpl(
    private val storage: CircleStorage,
) : CircleRepository {

    // How far it was fetched changes all the time, and says nothing about what is in it
    private val memberId = storage.account.map { it?.memberId }.distinctUntilChanged()

    override val circle: Flow<Circle?> = combine(memberId, storage.records, storage.ops) { memberId, records, ops ->
        memberId?.let { circleOf(it, records, ops) }
    }
        .distinctUntilChanged()
        .flowOn(Dispatchers.Default)

    override suspend fun apply(changes: List<CircleChange>) {
        val memberId = memberId.first() ?: return
        if (changes.isNotEmpty()) storage.enqueue(changes.map { it.toOp(memberId) })
    }
}
