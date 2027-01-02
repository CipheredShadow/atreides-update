package tachiyomi.data.circle

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.flow.Flow
import tachiyomi.data.Database
import tachiyomi.data.subscribeToList
import tachiyomi.data.subscribeToOneOrNull

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class CircleStorageImpl(
    private val database: Database,
) : CircleStorage {

    private val queries = database.circleQueries

    override val account: Flow<CircleAccount?> = queries.getAccount(::CircleAccount).subscribeToOneOrNull()

    override val records: Flow<List<CircleRecord>> = queries
        .getRecords { id, kind, author, rev, audience, isClosed, body ->
            CircleRecord(
                id = id,
                kind = kind,
                author = author,
                rev = rev,
                closed = isClosed,
                audience = audience?.let { CircleJson.decodeFromString(it) },
                body = CircleJson.decodeFromString(body),
            )
        }
        .subscribeToList()

    private val opsQuery = queries.getOps { op, type, kind, recordId, rev, body, audience, refusal ->
        WaitingOp(
            op = CircleOp(
                op = op,
                type = CircleOp.Type.valueOf(type),
                kind = kind,
                id = recordId,
                rev = rev,
                body = body?.let { CircleJson.decodeFromString(it) },
                audience = audience?.let { CircleJson.decodeFromString(it) },
            ),
            refusal = refusal,
        )
    }

    override val ops: Flow<List<WaitingOp>> = opsQuery.subscribeToList()

    override suspend fun signIn(server: String, memberId: String) {
        database.transaction {
            val before = queries.getAccount(::CircleAccount).awaitAsOneOrNull()
            if (before?.server == server && before.memberId == memberId) return@transaction
            deleteAll()
            queries.setAccount(server = server, memberId = memberId)
        }
    }

    override suspend fun signOut() {
        database.transaction { deleteAll() }
    }

    private suspend fun deleteAll() {
        queries.deleteAccount()
        queries.deleteRecords()
        queries.deleteOps()
    }

    override suspend fun startOver(epoch: String) {
        database.transaction {
            queries.deleteRecords()
            queries.setEpoch(epoch)
        }
    }

    override suspend fun save(records: List<CircleRecord>, cursor: Long) {
        database.transaction {
            records.forEach { record ->
                val body = record.body
                if (record.deleted || body == null) {
                    queries.deleteRecord(record.id)
                } else {
                    queries.putRecord(
                        id = record.id,
                        kind = record.kind,
                        author = record.author,
                        rev = record.rev,
                        audience = record.audience?.let { CircleJson.encodeToString(it) },
                        isClosed = record.closed,
                        body = CircleJson.encodeToString(body),
                    )
                }
            }
            queries.setCursor(cursor)
        }
    }

    override suspend fun enqueue(ops: List<CircleOp>) {
        database.transaction {
            ops.forEach { op ->
                queries.deleteOpsOf(op.id)
                queries.insertOp(
                    op = op.op,
                    type = op.type.name,
                    kind = op.kind,
                    recordId = op.id,
                    rev = op.rev,
                    body = op.body?.let { CircleJson.encodeToString(it) },
                    audience = op.audience?.let { CircleJson.encodeToString(it) },
                )
            }
        }
    }

    override suspend fun settle(results: List<CircleOpResult>) {
        database.transaction {
            val waiting = opsQuery.awaitAsList().associateBy { it.op.op }
            results.forEach { result ->
                // Gone when the user changed the same thing again in the meantime
                val op = waiting[result.op]?.op ?: return@forEach
                val isLost = !result.ok && op.kind == CircleKind.COMMENT && op.type == CircleOp.Type.Put
                // Only words are worth showing as refused. Anything else goes back to what the server has
                if (isLost) {
                    queries.refuseOp(
                        refusal = result.code ?: "invalid",
                        op = op.op,
                    )
                } else {
                    queries.deleteOp(op.op)
                }
            }
        }
    }
}
