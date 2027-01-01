package tachiyomi.domain.circle.repository

import kotlinx.coroutines.flow.Flow
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CirclePage

interface CircleRepository {

    /** Null until the user has joined. */
    val circle: Flow<Circle?>

    suspend fun createMine(name: String)

    /** Does nothing before the user has joined. */
    suspend fun updateMine(change: (CirclePage) -> CirclePage)

    suspend fun savePage(page: CirclePage)

    suspend fun removePage(memberId: String)
}
