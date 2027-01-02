package tachiyomi.domain.circle.interactor

import dev.zacsweers.metro.Inject
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.repository.CircleRepository

@Inject
class GetCircle(
    private val repository: CircleRepository,
) {
    fun subscribe(): Flow<Circle?> = repository.circle

    suspend fun await(): Circle? = repository.circle.first()
}
