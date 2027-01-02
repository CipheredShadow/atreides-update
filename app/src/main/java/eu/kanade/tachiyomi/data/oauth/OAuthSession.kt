package eu.kanade.tachiyomi.data.oauth

import eu.kanade.tachiyomi.network.POST
import eu.kanade.tachiyomi.util.PkceUtil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.FormBody
import okhttp3.Headers.Companion.headersOf
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import tachiyomi.core.common.preference.Preference
import java.io.IOException
import kotlin.time.Clock
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant

/**
 * A login on the site of a service, which hands back tokens instead of a password. Uses PKCE, since an app can't keep a
 * secret of its own.
 */
class OAuthSession(
    client: OkHttpClient,
    private val json: Json,
    private val config: Config,
    private val tokensPreference: Preference<String>,
    private val pendingPreference: Preference<String>,
    private val onExpired: () -> Unit = {},
    private val clock: Clock = Clock.System,
) {

    /**
     * @param clientId what the service knows the app by, empty while it isn't registered there.
     * @param issuer what the service has to call itself when it sends the user back, if it does.
     * @param deviceUrl where to get a code the user types on the site of the service, if it logs in that way.
     */
    data class Config(
        val serviceName: String,
        val clientId: String,
        val redirectUri: String,
        val authorizeUrl: String,
        val tokenUrl: String,
        val scope: String,
        val extraParameters: Map<String, String> = emptyMap(),
        val issuer: String? = null,
        val deviceUrl: String? = null,
    )

    // Sending a used refresh token a second time can end the whole login, so it's never repeated behind our back
    private val tokenClient = client.newBuilder().retryOnConnectionFailure(false).build()

    val isConfigured: Boolean get() = config.clientId.isNotEmpty()

    /** @return the page to log in on. What [finish] needs is stored, as the app may be closed until it comes back. */
    fun start(): HttpUrl {
        check(isConfigured) { "${config.serviceName} has no client id" }
        val codes = PkceUtil.generateS256Codes()
        val pending = PendingLogin(state = PkceUtil.generateCodeVerifier(), verifier = codes.codeVerifier)
        pendingPreference.set(json.encodeToString(pending))

        return config.authorizeUrl.toHttpUrl().newBuilder()
            .addQueryParameter("client_id", config.clientId)
            .addQueryParameter("redirect_uri", config.redirectUri)
            .addQueryParameter("response_type", "code")
            .addQueryParameter("scope", config.scope)
            .addQueryParameter("state", pending.state)
            .addQueryParameter("code_challenge", codes.codeChallenge)
            .addQueryParameter("code_challenge_method", "S256")
            .apply { config.extraParameters.forEach { (name, value) -> addQueryParameter(name, value) } }
            .build()
    }

    /** @param result the parameters the service sent the user back with. */
    suspend fun finish(result: Map<String, String?>) {
        val pending = pendingPreference.get()
            .takeIf { it.isNotEmpty() }
            ?.let { json.decodeFromString<PendingLogin>(it) }
        // Any app can open the link back, so it only counts as an answer to a login that was started here
        if (pending == null || result["state"] != pending.state) {
            throw IOException("${config.serviceName}: this login was not started here")
        }
        pendingPreference.delete()

        result["error"]?.let { throw IOException("${config.serviceName}: ${result["error_description"] ?: it}") }
        val issuer = result["iss"]
        if (config.issuer != null && issuer != null && issuer != config.issuer) {
            throw IOException("${config.serviceName}: the login came from somewhere else")
        }
        val code = result["code"] ?: throw IOException("${config.serviceName}: the login was not completed")

        withContext(Dispatchers.IO) {
            val form = FormBody.Builder()
                .add("grant_type", "authorization_code")
                .add("code", code)
                .add("redirect_uri", config.redirectUri)
                .add("code_verifier", pending.verifier)
                .add("client_id", config.clientId)
                .build()
            tokenClient.newCall(POST(config.tokenUrl, ACCEPT_JSON, form)).execute().use { response ->
                if (!response.isSuccessful) throw IOException("${config.serviceName}: login failed (${response.code})")
                val _ = save(json.decodeFromString(response.body.string()), refreshToken = null)
            }
        }
    }

    /** @return the code to type on the site of the service. [finishDevice] waits until that is done. */
    suspend fun startDevice(): DeviceLogin = withContext(Dispatchers.IO) {
        check(isConfigured) { "${config.serviceName} has no client id" }
        val url = checkNotNull(config.deviceUrl) { "${config.serviceName} has no login with a code" }
        val form = FormBody.Builder().add("client_id", config.clientId).add("scope", config.scope).build()
        tokenClient.newCall(POST(url, ACCEPT_JSON, form)).execute().use { response ->
            if (!response.isSuccessful) throw IOException("${config.serviceName}: login failed (${response.code})")
            json.decodeFromString<DeviceLogin>(response.body.string())
        }
    }

    suspend fun finishDevice(login: DeviceLogin) = withContext(Dispatchers.IO) {
        val form = FormBody.Builder()
            .add("grant_type", "urn:ietf:params:oauth:grant-type:device_code")
            .add("device_code", login.deviceCode)
            .add("client_id", config.clientId)
            .build()
        val deadline = clock.now() + login.expiresIn.seconds
        var interval = login.interval.seconds
        while (clock.now() < deadline) {
            delay(interval)
            val received = try {
                tokenClient.newCall(POST(config.tokenUrl, ACCEPT_JSON, form)).execute().use {
                    json.decodeFromString<TokenResponse>(it.body.string())
                }
            } catch (_: IOException) {
                // The connection can drop while the user is in the browser
                continue
            }
            when (received.error) {
                null -> {
                    val _ = save(received, refreshToken = null)
                    return@withContext
                }
                "authorization_pending" -> Unit
                "slow_down" -> interval += SLOW_DOWN
                else -> throw IOException("${config.serviceName}: ${received.errorDescription ?: received.error}")
            }
        }
        throw IOException("${config.serviceName}: the code has expired")
    }

    fun clear() {
        tokensPreference.delete()
        pendingPreference.delete()
    }

    /** Adds the token to requests, and renews it when it is or turns out to be expired. */
    val interceptor = Interceptor { chain ->
        val token = getAccessToken(rejected = null)
        val response = chain.proceed(chain.request().newBuilder().header("Authorization", "Bearer $token").build())
        if (response.code != 401) return@Interceptor response

        response.close()
        val newToken = getAccessToken(rejected = token)
        chain.proceed(chain.request().newBuilder().header("Authorization", "Bearer $newToken").build())
    }

    @Synchronized
    private fun getAccessToken(rejected: String?): String {
        val tokens = tokensPreference.get()
            .takeIf { it.isNotEmpty() }
            ?.let { json.decodeFromString<Tokens>(it) }
            ?: throw loginExpired()
        if (tokens.accessToken != rejected && !tokens.isExpired()) return tokens.accessToken

        val refreshToken = tokens.refreshToken ?: throw expire()
        val form = FormBody.Builder()
            .add("grant_type", "refresh_token")
            .add("refresh_token", refreshToken)
            .add("client_id", config.clientId)
            .build()
        return tokenClient.newCall(POST(config.tokenUrl, ACCEPT_JSON, form)).execute().use { response ->
            when {
                response.isSuccessful -> {
                    val received = json.decodeFromString<TokenResponse>(response.body.string())
                    // GitHub answers with 200 when it refuses too
                    if (received.error != null) throw expire()
                    save(received, refreshToken).accessToken
                }
                response.code == 400 || response.code == 401 -> throw expire()
                else -> throw IOException("${config.serviceName}: could not renew the login (${response.code})")
            }
        }
    }

    /** @param refreshToken the one to keep if [received] has no new one. */
    private fun save(received: TokenResponse, refreshToken: String?): Tokens {
        val tokens = Tokens(
            accessToken = received.accessToken ?: throw IOException("${config.serviceName}: login failed"),
            refreshToken = received.refreshToken ?: refreshToken,
            expiresAt = received.expiresIn
                ?.let { (clock.now() + it.seconds).toEpochMilliseconds() }
                ?: Long.MAX_VALUE,
        )
        tokensPreference.set(json.encodeToString(tokens))
        return tokens
    }

    private fun expire(): IOException {
        clear()
        onExpired()
        return loginExpired()
    }

    private fun loginExpired() = IOException("${config.serviceName}: log in again in Settings")

    private fun Tokens.isExpired() =
        clock.now() >= Instant.fromEpochMilliseconds(expiresAt) - RENEW_AHEAD

    @Serializable
    data class DeviceLogin(
        @SerialName("device_code") val deviceCode: String,
        @SerialName("user_code") val userCode: String,
        @SerialName("verification_uri") val verificationUri: String,
        @SerialName("expires_in") val expiresIn: Long,
        val interval: Long = 5,
    )

    @Serializable
    private data class PendingLogin(val state: String, val verifier: String)

    @Serializable
    private data class Tokens(val accessToken: String, val refreshToken: String?, val expiresAt: Long)

    @Serializable
    private data class TokenResponse(
        @SerialName("access_token") val accessToken: String? = null,
        @SerialName("refresh_token") val refreshToken: String? = null,
        @SerialName("expires_in") val expiresIn: Long? = null,
        val error: String? = null,
        @SerialName("error_description") val errorDescription: String? = null,
    )

    private companion object {
        val RENEW_AHEAD = 5.minutes
        val SLOW_DOWN = 5.seconds
        val ACCEPT_JSON = headersOf("Accept", "application/json")
    }
}
