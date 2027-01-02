package tachiyomi.data.release

import okhttp3.OkHttpClient

interface ReleaseClient {

    /** Has the login that the releases of a private repository need. */
    val client: OkHttpClient
}
