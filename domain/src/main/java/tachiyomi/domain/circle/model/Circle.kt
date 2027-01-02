package tachiyomi.domain.circle.model

/**
 * What all members share, put together.
 *
 * @param resolved ids of the comments whose conversations were settled.
 */
data class Circle(val mine: CirclePage, val friends: List<CirclePage>, val resolved: Set<String> = emptySet()) {

    val pages: List<CirclePage> = listOf(mine) + friends

    val members: List<CircleMember> = pages.map { it.member }

    /** Everything that was recommended. What was shared last comes first. */
    val shelf: List<CircleEntry> = pages
        .flatMap { page -> page.shares.map { it.title } }
        .groupBy { it.key }
        .map { (key, titles) -> entryOf(key, titles.first()) }
        .sortedByDescending { entry -> entry.shares.maxOf { it.value.sharedAt } }

    /** Every conversation, the newest first. */
    val threads: List<CircleThread> = run {
        val comments = pages.flatMap { page -> page.comments.map { Authored(page.member, it) } }
        val replies = comments.filter { it.value.parentId != null }.groupBy { it.value.parentId }
        comments
            .filter { it.value.parentId == null }
            .map { comment ->
                CircleThread(
                    comment = comment,
                    replies = replies[comment.value.id].orEmpty().sortedBy { it.value.writtenAt },
                    isMine = comment.member.id == mine.member.id,
                    isResolved = comment.value.id in resolved,
                )
            }
            .sortedByDescending { it.comment.value.writtenAt }
    }

    fun entry(key: String): CircleEntry? {
        val title = pages.firstNotNullOfOrNull { page ->
            page.shares.find { it.title.key == key }?.title
                ?: page.readings.find { it.title.key == key }?.title
                ?: page.comments.find { it.title.key == key }?.title
        }
        return title?.let { entryOf(key, it) }
    }

    fun threadsOf(key: String): List<CircleThread> = threads.filter { it.comment.value.title.key == key }

    private fun entryOf(key: String, title: CircleTitle) = CircleEntry(
        title = title,
        shares = pages
            .mapNotNull { page -> page.shares.find { it.title.key == key }?.let { Authored(page.member, it) } }
            .sortedBy { it.value.sharedAt },
        readings = pages
            .mapNotNull { page -> page.readings.find { it.title.key == key }?.let { Authored(page.member, it) } },
    )
}

data class Authored<T>(val member: CircleMember, val value: T)

data class CircleEntry(
    val title: CircleTitle,
    val shares: List<Authored<CircleShare>>,
    val readings: List<Authored<CircleReading>>,
) {
    fun isFor(memberId: String): Boolean = shares.any { memberId in it.value.recipients }
}

data class CircleThread(
    val comment: Authored<CircleComment>,
    val replies: List<Authored<CircleComment>>,
    val isMine: Boolean,
    val isResolved: Boolean,
) {
    val id: String get() = comment.value.id
}
