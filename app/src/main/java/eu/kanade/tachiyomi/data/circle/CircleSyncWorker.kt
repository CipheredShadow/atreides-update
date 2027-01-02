package eu.kanade.tachiyomi.data.circle

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkerParameters
import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.util.system.workManager
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerializationException
import logcat.LogPriority
import mihon.app.di.AppGraph
import mihon.core.metro.metroGraph
import tachiyomi.core.common.util.system.logcat
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.minutes

/** Sends what the user did offline once there is a connection, without the app being open. */
class CircleSyncWorker(private val context: Context, workerParams: WorkerParameters) :
    CoroutineWorker(context, workerParams) {

    @Inject lateinit var sync: CircleSync

    override suspend fun doWork(): Result {
        context.metroGraph<AppGraph>().inject(this)
        if (runAttemptCount >= MAX_ATTEMPTS) return Result.failure()
        try {
            val _ = withTimeoutOrNull(2.minutes) { sync.syncOnce() }
        } catch (e: IOException) {
            logcat(LogPriority.INFO) { "Can't send to the Circle yet: ${e.message}" }
        } catch (e: SerializationException) {
            logcat(LogPriority.ERROR) { "Can't read what the Circle's server sent: ${e::class.simpleName}" }
        }
        return if (sync.hasWaiting()) Result.retry() else Result.success()
    }

    companion object {
        private const val TAG = "CircleSync"

        /** Opening the app sends everything as well, so it needn't be tried forever. */
        private const val MAX_ATTEMPTS = 8

        fun setupTask(context: Context) {
            val request = OneTimeWorkRequestBuilder<CircleSyncWorker>()
                .setConstraints(Constraints(requiredNetworkType = NetworkType.CONNECTED))
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 5, TimeUnit.MINUTES)
                .addTag(TAG)
                .build()
            val _ = context.workManager.enqueueUniqueWork(TAG, ExistingWorkPolicy.REPLACE, request)
        }
    }
}
