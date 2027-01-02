package tachiyomi.domain.release.interactor

import dev.zacsweers.metro.Inject
import tachiyomi.domain.release.model.Release
import tachiyomi.domain.release.service.ReleaseService

@Inject
class GetApplicationRelease(
    private val service: ReleaseService,
) {
    suspend fun await(arguments: Arguments): Result {
        val release = service.latest(arguments) ?: return Result.NoNewUpdate

        // Check if latest version is different from current version
        val isNewVersion = isNewVersion(
            arguments.isNightly,
            arguments.commitCount,
            arguments.versionName,
            release.version,
        )
        return when {
            isNewVersion -> Result.NewUpdate(release)
            else -> Result.NoNewUpdate
        }
    }

    private fun isNewVersion(
        isNightly: Boolean,
        commitCount: Int,
        versionName: String,
        versionTag: String,
    ): Boolean {
        return if (isNightly) {
            // Nightly builds are tagged as something like "r1234"
            versionTag.filter(Char::isDigit).toInt() > commitCount
        } else {
            // Release builds are tagged as something like "v0.1.2"
            val new = parseVersion(versionTag)
            val old = parseVersion(versionName)
            val change = List(maxOf(new.size, old.size)) { new.getOrElse(it) { 0 } - old.getOrElse(it) { 0 } }
                .firstOrNull { it != 0 }
            change != null && change > 0
        }
    }

    /** The numbers of a version, without what is added for the kind of build, as in "0.1.2-8353". */
    private fun parseVersion(version: String): List<Int> =
        versionNumbers.find(version)?.value.orEmpty().split(".").mapNotNull { it.toIntOrNull() }

    data class Arguments(
        val isFoss: Boolean,
        val isNightly: Boolean,
        val commitCount: Int,
        val versionName: String,
        val repository: String,
        val forceCheck: Boolean = false,
    )

    sealed interface Result {
        data class NewUpdate(val release: Release) : Result
        data object NoNewUpdate : Result
        data object OsTooOld : Result
    }

    private companion object {
        val versionNumbers = Regex("""\d+(\.\d+)*""")
    }
}
