package eu.kanade.tachiyomi.data.updater

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.domain.base.BasePreferences
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.data.oauth.OAuthSession
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import tachiyomi.core.common.preference.Preference
import tachiyomi.data.release.ReleaseClient

/** The login to GitHub for updates from a private repository. Builds without a client id update from a public one. */
@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class GitHubLogin(
    private val networkHelper: NetworkHelper,
    json: Json,
    preferences: BasePreferences,
) : ReleaseClient {

    val tokens: Preference<String> = preferences.gitHubTokens

    val session = OAuthSession(
        client = networkHelper.client,
        json = json,
        config = OAuthSession.Config(
            serviceName = "GitHub",
            clientId = BuildConfig.GITHUB_CLIENT_ID,
            redirectUri = "",
            authorizeUrl = "https://github.com/login/oauth/authorize",
            tokenUrl = "https://github.com/login/oauth/access_token",
            scope = "",
            deviceUrl = "https://github.com/login/device/code",
        ),
        tokensPreference = tokens,
        pendingPreference = preferences.gitHubPendingLogin,
    )

    val isNeeded: Boolean get() = session.isConfigured && tokens.get().isEmpty()

    private val loggedInClient by lazy {
        networkHelper.client.newBuilder().addInterceptor(session.interceptor).build()
    }

    override val client: OkHttpClient get() = if (session.isConfigured) loggedInClient else networkHelper.client
}
