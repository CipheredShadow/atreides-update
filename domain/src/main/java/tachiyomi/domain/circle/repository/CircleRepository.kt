package tachiyomi.domain.circle.repository

import kotlinx.coroutines.flow.Flow
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleChange

interface CircleRepository {
    /** With what wasn't sent yet. Null until the user has joined and got to know the members. */
    val circle: Flow<Circle?>

    /** Saves [changes] on this device and sends them as soon as possible. Does nothing before the user has joined. */
    suspend fun apply(changes: List<CircleChange>)
}
