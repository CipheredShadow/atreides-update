package eu.kanade.tachiyomi.data.circle

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import tachiyomi.domain.circle.model.CirclePage
import java.util.UUID

/** The page of a member as the file it is kept and sent as. */
object CirclePageFile {

    /** Far more than years of comments take, so a file picked by mistake isn't read into memory whole. */
    const val MAX_BYTES = 10 * 1024 * 1024

    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }

    fun encode(page: CirclePage): String = json.encodeToString(page)

    /** @throws SerializationException when [text] isn't the page of a member. */
    fun decode(text: String): CirclePage {
        val page = json.decodeFromString<CirclePage>(text)
        try {
            require(UUID.fromString(page.member.id).toString() == page.member.id)
        } catch (e: IllegalArgumentException) {
            throw SerializationException("The member has no valid id", e)
        }
        if (page.member.name.isBlank()) throw SerializationException("The member has no name")
        return page
    }
}
