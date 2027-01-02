package tachiyomi.domain.circle.model

/** One thing the user does in the Circle. */
sealed interface CircleChange {
    data class Rename(val name: String) : CircleChange

    /** Takes the place of what the user said about the same title before. */
    data class Share(val share: CircleShare) : CircleChange
    data class Unshare(val titleKey: String) : CircleChange
    data class SetReading(val reading: CircleReading) : CircleChange
    data class RemoveReading(val titleKey: String) : CircleChange
    data class Comment(val comment: CircleComment) : CircleChange
    data class DeleteComment(val id: String) : CircleChange
    data class Resolve(val commentId: String, val isResolved: Boolean) : CircleChange
}
