package eu.kanade.presentation.circle

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.relativeDateText
import eu.kanade.presentation.util.formatChapterNumber
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Schedule
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.model.Authored
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CircleThread
import tachiyomi.domain.circle.model.MAX_CIRCLE_TEXT
import tachiyomi.domain.circle.service.CircleLock
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import java.util.UUID
import kotlin.time.Clock

/** The first letter of a member's name, which stands for them where there is no room for it. */
@Composable
fun MemberBadge(member: CircleMember, modifier: Modifier = Modifier, size: Dp = 32.dp) {
    Box(
        modifier = modifier
            .size(size)
            .background(MaterialTheme.colorScheme.secondaryContainer, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = member.name.take(1).uppercase(),
            color = MaterialTheme.colorScheme.onSecondaryContainer,
            style = MaterialTheme.typography.labelLarge,
        )
    }
}

/** What can be done with a conversation. */
class CircleThreadActions(
    private val edit: (suspend EditCircle.() -> Unit) -> Unit,
    /** Shows the place a conversation is about, or null when that is where the user is. */
    val onOpen: ((CircleThread) -> Unit)? = null,
) {
    fun reply(thread: CircleThread, text: String) = edit {
        comment(
            CircleComment(
                id = UUID.randomUUID().toString(),
                title = thread.comment.value.title,
                text = text.trim(),
                parentId = thread.id,
                writtenAt = Clock.System.now(),
            ),
        )
    }

    fun delete(id: String) = edit { deleteComment(id) }

    fun setResolved(thread: CircleThread, isResolved: Boolean) = edit { setResolved(thread.id, isResolved) }
}

/**
 * @param lock why it is still closed to the user, or null when it is open.
 * @param mineId the member the user is, who can take back what they wrote.
 * @param showsTitle whether it is listed among those of other titles.
 */
@Composable
fun CircleThreadCard(
    thread: CircleThread,
    lock: CircleLock?,
    mineId: String,
    actions: CircleThreadActions,
    modifier: Modifier = Modifier,
    showsTitle: Boolean = false,
) {
    var isRevealed by rememberSaveable(thread.id) { mutableStateOf(false) }
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(
            modifier = Modifier.padding(MaterialTheme.padding.medium),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        ) {
            val comment = thread.comment.value
            if (showsTitle) {
                Text(
                    text = comment.title.title,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.titleSmall,
                )
            }
            comment.anchor?.let {
                Text(
                    text = it.placeText(),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
            if (lock != null && !isRevealed) {
                LockedComment(
                    thread = thread,
                    lock = lock,
                    onReveal = { isRevealed = true }.takeIf { lock is CircleLock.AtPlace },
                )
            } else {
                OpenThread(thread = thread, mineId = mineId, actions = actions)
            }
        }
    }
}

@Composable
private fun CircleAnchor.placeText(): String {
    val chapter = if (chapterNumber >= 0) {
        stringResource(MR.strings.display_mode_chapter, formatChapterNumber(chapterNumber))
    } else {
        chapterName
    }
    val spot = page ?: return chapter
    return stringResource(MR.strings.circle_place_page, chapter, spot.index + 1)
}

@Composable
private fun LockedComment(thread: CircleThread, lock: CircleLock, onReveal: (() -> Unit)?) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(MaterialSymbols.Rounded.Schedule, contentDescription = null)
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = stringResource(MR.strings.circle_locked, thread.comment.member.name),
                style = MaterialTheme.typography.bodyLarge,
            )
            Text(
                text = when (lock) {
                    is CircleLock.UntilDate -> stringResource(MR.strings.circle_opens_on, relativeDateText(lock.date))
                    is CircleLock.AfterChapter ->
                        stringResource(MR.strings.circle_opens_after, formatChapterNumber(lock.chapter))
                    is CircleLock.AtPlace -> stringResource(MR.strings.circle_opens_there)
                },
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyMedium,
            )
        }
    }
    if (onReveal != null) {
        TextButton(onClick = onReveal) { Text(stringResource(MR.strings.circle_reveal)) }
    }
}

@Composable
private fun OpenThread(thread: CircleThread, mineId: String, actions: CircleThreadActions) {
    var isReplying by rememberSaveable(thread.id) { mutableStateOf(false) }
    var reply by rememberSaveable(thread.id) { mutableStateOf("") }
    var toDelete by remember { mutableStateOf<String?>(null) }

    thread.comment.value.anchor?.text?.let {
        Text(
            text = it.quote,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontStyle = FontStyle.Italic,
            maxLines = 4,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.bodyMedium,
        )
    }
    (listOf(thread.comment) + thread.replies).forEach { comment ->
        CommentRow(
            comment = comment,
            onDelete = { toDelete = comment.value.id }.takeIf { comment.member.id == mineId },
        )
    }
    if (thread.isResolved) {
        Text(
            text = stringResource(MR.strings.circle_resolved),
            color = MaterialTheme.colorScheme.primary,
            style = MaterialTheme.typography.labelMedium,
        )
    }
    if (isReplying) {
        OutlinedTextField(
            value = reply,
            onValueChange = { reply = it.take(MAX_CIRCLE_TEXT) },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(stringResource(MR.strings.circle_reply)) },
            maxLines = 6,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        )
    }
    FlowRow {
        if (isReplying) {
            TextButton(
                onClick = {
                    actions.reply(thread, reply)
                    reply = ""
                    isReplying = false
                },
                enabled = reply.isNotBlank(),
            ) {
                Text(stringResource(MR.strings.circle_send))
            }
            TextButton(onClick = { isReplying = false }) { Text(stringResource(MR.strings.action_cancel)) }
            return@FlowRow
        }
        TextButton(onClick = { isReplying = true }) { Text(stringResource(MR.strings.circle_reply)) }
        TextButton(onClick = { actions.setResolved(thread, !thread.isResolved) }) {
            val label = if (thread.isResolved) MR.strings.circle_reopen else MR.strings.circle_resolve
            Text(stringResource(label))
        }
        if (actions.onOpen != null && thread.comment.value.anchor != null) {
            TextButton(onClick = { actions.onOpen(thread) }) { Text(stringResource(MR.strings.circle_go_there)) }
        }
    }

    toDelete?.let { id ->
        AlertDialog(
            onDismissRequest = { toDelete = null },
            text = { Text(stringResource(MR.strings.circle_delete_confirm)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        actions.delete(id)
                        toDelete = null
                    },
                ) {
                    Text(stringResource(MR.strings.action_delete))
                }
            },
            dismissButton = {
                TextButton(onClick = { toDelete = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

@Composable
private fun CommentRow(comment: Authored<CircleComment>, onDelete: (() -> Unit)?) {
    Row(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
        MemberBadge(comment.member)
        Column(modifier = Modifier.weight(1f)) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = comment.member.name,
                    modifier = Modifier.weight(1f, fill = false),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.labelLarge,
                )
                Text(
                    text = relativeDateText(comment.value.writtenAt),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelSmall,
                )
            }
            Text(text = comment.value.text, style = MaterialTheme.typography.bodyLarge)
            when (comment.value.delivery) {
                CircleComment.Delivery.Sent -> Unit
                CircleComment.Delivery.Waiting -> Text(
                    text = stringResource(MR.strings.circle_comment_waiting),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelSmall,
                )
                CircleComment.Delivery.Refused -> Text(
                    text = stringResource(MR.strings.circle_comment_refused),
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.labelSmall,
                )
            }
        }
        if (onDelete != null) {
            TextButton(onClick = onDelete) { Text(stringResource(MR.strings.action_delete)) }
        }
    }
}
