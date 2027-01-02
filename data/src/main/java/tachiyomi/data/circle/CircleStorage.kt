package tachiyomi.data.circle

import kotlinx.coroutines.flow.Flow

/** @param cursor how far into the changes of database [epoch] this device has come. */
data class CircleAccount(val server: String, val memberId: String, val epoch: String = "", val cursor: Long = 0)

/** What this device keeps of the Circle. */
interface CircleStorage {
    /** Null until the user has joined. */
    val account: Flow<CircleAccount?>
    val records: Flow<List<CircleRecord>>

    /** In the order they were made. */
    val ops: Flow<List<WaitingOp>>

    /** Keeps what is there when it is the same member again. */
    suspend fun signIn(server: String, memberId: String)
    suspend fun signOut()

    /** Forgets what was fetched, but not what waits to be sent. */
    suspend fun startOver(epoch: String)

    /** Saves [records] and how far they reach in one go, so stopping anywhere loses nothing. */
    suspend fun save(records: List<CircleRecord>, cursor: Long)

    /** Each takes the place of what waits for the same record, which it has in it. */
    suspend fun enqueue(ops: List<CircleOp>)

    /** Drops what the server has now, and marks what it refused. */
    suspend fun settle(results: List<CircleOpResult>)
}
