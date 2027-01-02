package eu.kanade.presentation.circle

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.components.relativeDateText
import eu.kanade.presentation.manga.components.MangaCover
import eu.kanade.presentation.util.titleRes
import eu.kanade.tachiyomi.data.circle.CircleSync
import eu.kanade.tachiyomi.ui.circle.CircleViewModel
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleEntry
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CirclePage
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleThread
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.domain.circle.service.lockFor
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.plus
import kotlin.time.Clock

private enum class Section(val title: StringResource) {
    Shelf(MR.strings.circle_section_shelf),
    Together(MR.strings.circle_section_together),
    Notes(MR.strings.circle_section_notes),
}

@Composable
fun CircleContent(
    state: CircleViewModel.State,
    viewModel: CircleViewModel,
    contentPadding: PaddingValues,
    onOpenTitle: (String) -> Unit,
    onOpenThread: (CircleThread) -> Unit,
) {
    val circle = state.circle
    val isSignedOut = state.status == CircleSync.Status.SignedOut
    if (!state.isJoined || (circle == null && isSignedOut)) {
        JoinCircle(
            isBusy = state.isBusy,
            onJoin = viewModel::join,
            onSetUp = viewModel::setUp,
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .imePadding()
                .padding(contentPadding)
                .padding(MaterialTheme.padding.medium),
        )
        return
    }
    if (circle == null) {
        Column(modifier = Modifier.padding(contentPadding).padding(MaterialTheme.padding.medium)) {
            ConnectionLine(state.status, viewModel::retry)
        }
        return
    }

    var section by rememberSaveable { mutableStateOf(Section.Shelf) }
    var isForMe by rememberSaveable { mutableStateOf(false) }
    val mineId = circle.mine.member.id
    val actions = CircleThreadActions(edit = viewModel::edit, onOpen = onOpenThread)
    LazyColumn(
        modifier = Modifier.fillMaxSize().imePadding(),
        contentPadding = contentPadding + PaddingValues(MaterialTheme.padding.medium),
        verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium),
    ) {
        if (isSignedOut) {
            item(key = "join") {
                Text(
                    text = stringResource(MR.strings.circle_signed_out),
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyLarge,
                )
                JoinCircle(isBusy = state.isBusy, onJoin = viewModel::join, onSetUp = viewModel::setUp)
            }
        } else if (state.status != CircleSync.Status.Connected) {
            item(key = "connection") { ConnectionLine(state.status, viewModel::retry) }
        }
        item(key = "sections") {
            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                Section.entries.forEachIndexed { index, option ->
                    SegmentedButton(
                        selected = option == section,
                        onClick = { section = option },
                        shape = SegmentedButtonDefaults.itemShape(index, Section.entries.size),
                        icon = {},
                    ) {
                        Text(stringResource(option.title), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        when (section) {
            Section.Shelf -> shelf(
                circle = circle,
                isForMe = isForMe,
                onFilter = { isForMe = it },
                onOpenTitle = onOpenTitle,
            )
            Section.Together -> together(circle, state, viewModel, onOpenTitle)
            Section.Notes -> {
                if (circle.threads.isEmpty()) hint(MR.strings.circle_notes_empty)
                items(circle.threads.sortedBy { it.isResolved }, key = { it.id }) { thread ->
                    val progress = state.progress[thread.comment.value.title.key] ?: CircleProgress.None
                    CircleThreadCard(
                        thread = thread,
                        lock = thread.lockFor(progress, Clock.System.now()),
                        mineId = mineId,
                        actions = actions,
                        modifier = Modifier.clickable { onOpenTitle(thread.comment.value.title.key) },
                        showsTitle = true,
                    )
                }
            }
        }
    }

    if (state.offeredCount > 0) OfferDialog(state.offeredCount, onAnswer = viewModel::answerOffer)
}

private fun LazyListScope.hint(text: StringResource) {
    item(key = "hint") {
        Text(
            text = stringResource(text),
            modifier = Modifier.padding(vertical = MaterialTheme.padding.large),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyLarge,
        )
    }
}

private fun LazyListScope.shelf(
    circle: Circle,
    isForMe: Boolean,
    onFilter: (Boolean) -> Unit,
    onOpenTitle: (String) -> Unit,
) {
    if (circle.shelf.isEmpty()) {
        hint(MR.strings.circle_shelf_empty)
        return
    }
    item(key = "filter") {
        FilterChip(
            selected = isForMe,
            onClick = { onFilter(!isForMe) },
            label = { Text(stringResource(MR.strings.circle_for_you)) },
        )
    }
    val entries = circle.shelf.filter { !isForMe || it.isFor(circle.mine.member.id) }
    if (entries.isEmpty()) hint(MR.strings.circle_for_you_empty)
    items(entries, key = { it.title.key }) { entry ->
        ShelfCard(
            entry = entry,
            comments = circle.threadsOf(entry.title.key).sumOf { 1 + it.replies.size },
            onClick = { onOpenTitle(entry.title.key) },
        )
    }
}

@Composable
private fun ShelfCard(entry: CircleEntry, comments: Int, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(
            modifier = Modifier.padding(MaterialTheme.padding.medium),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        ) {
            val share = entry.shares.last()
            Row(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium)) {
                MangaCover.Book(
                    data = entry.title.cover,
                    modifier = Modifier.width(80.dp),
                    title = entry.title.title,
                    shape = MaterialTheme.shapes.small,
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.extraSmall),
                ) {
                    Text(
                        text = entry.title.title,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.titleMedium,
                    )
                    Text(
                        text = listOfNotNull(
                            stringResource(entry.title.type.titleRes),
                            share.value.rating?.let { stringResource(MR.strings.circle_rating, it) },
                        ).joinToString(" · "),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    Text(
                        text = stringResource(
                            MR.strings.circle_recommended_by,
                            entry.shares.joinToString { it.member.name },
                        ),
                        color = MaterialTheme.colorScheme.primary,
                        style = MaterialTheme.typography.labelLarge,
                    )
                }
            }
            if (share.value.note.isNotEmpty()) {
                Text(
                    text = share.value.note,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
            entry.readings.forEach { ReadingRow(it) }
            if (comments > 0) {
                Text(
                    text = pluralStringResource(MR.plurals.circle_comments, comments, comments),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
        }
    }
}

private fun LazyListScope.together(
    circle: Circle,
    state: CircleViewModel.State,
    viewModel: CircleViewModel,
    onOpenTitle: (String) -> Unit,
) {
    val reading = circle.pages
        .flatMap { page -> page.readings.filter { it.status == CircleStatus.Reading }.map { it.title.key } }
        .groupingBy { it }.eachCount()
        .entries.sortedByDescending { it.value }
        .mapNotNull { circle.entry(it.key) }
    if (reading.isEmpty()) hint(MR.strings.circle_together_empty)
    items(reading, key = { it.title.key }) { entry ->
        Surface(
            onClick = { onOpenTitle(entry.title.key) },
            modifier = Modifier.fillMaxWidth(),
            shape = MaterialTheme.shapes.large,
            color = MaterialTheme.colorScheme.surfaceContainerLow,
        ) {
            Column(
                modifier = Modifier.padding(MaterialTheme.padding.medium),
                verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
            ) {
                Text(
                    text = entry.title.title,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.titleMedium,
                )
                entry.readings.forEach { ReadingRow(it) }
            }
        }
    }
    item(key = "members") { CircleMembers(circle, state, viewModel) }
}

/** How fresh what is on screen is. Says nothing while all is well. */
@Composable
private fun ConnectionLine(status: CircleSync.Status, onRetry: () -> Unit) {
    val text = when (status) {
        CircleSync.Status.Connected, CircleSync.Status.SignedOut -> return
        CircleSync.Status.Syncing -> MR.strings.circle_syncing
        CircleSync.Status.Offline -> MR.strings.circle_offline
        CircleSync.Status.Failed -> MR.strings.circle_sync_failed
        CircleSync.Status.Outdated -> MR.strings.circle_outdated
    }
    Row(
        horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = stringResource(text),
            modifier = Modifier.weight(1f),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium,
        )
        if (status == CircleSync.Status.Offline || status == CircleSync.Status.Failed) {
            TextButton(onClick = onRetry) { Text(stringResource(MR.strings.action_retry)) }
        }
    }
}

@Composable
private fun OfferDialog(count: Int, onAnswer: (Boolean) -> Unit) {
    AlertDialog(
        onDismissRequest = {},
        title = { Text(stringResource(MR.strings.circle_import_title)) },
        text = { Text(pluralStringResource(MR.plurals.circle_import_info, count, count)) },
        confirmButton = {
            TextButton(onClick = { onAnswer(true) }) { Text(stringResource(MR.strings.circle_import)) }
        },
        dismissButton = {
            TextButton(onClick = { onAnswer(false) }) { Text(stringResource(MR.strings.circle_import_decline)) }
        },
    )
}
