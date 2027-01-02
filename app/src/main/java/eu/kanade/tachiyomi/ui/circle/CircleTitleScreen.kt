package eu.kanade.tachiyomi.ui.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metrox.viewmodel.assistedMetroViewModel
import eu.kanade.presentation.circle.CircleCommentSheet
import eu.kanade.presentation.circle.CircleThreadActions
import eu.kanade.presentation.circle.CircleThreadCard
import eu.kanade.presentation.circle.MemberBadge
import eu.kanade.presentation.circle.ReadingRow
import eu.kanade.presentation.circle.label
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.manga.components.MangaCover
import eu.kanade.presentation.util.titleRes
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.launch
import mihon.core.navigation.CircleTitleRoute
import mihon.core.navigation.GlobalSearchRoute
import mihon.core.navigation.LocalNavigator
import mihon.core.navigation.MangaRoute
import tachiyomi.domain.circle.model.Authored
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.service.lockFor
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.domain.source.model.BookSourceIds
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.util.plus
import kotlin.time.Clock

/** A title of the Circle: who recommended it, where everyone is with it, and what they say about it. */
@Composable
fun CircleTitleScreen(key: String) {
    val context = LocalContext.current
    val navigator = LocalNavigator.current
    val scope = rememberCoroutineScope()
    val viewModel = assistedMetroViewModel<CircleTitleViewModel, CircleTitleViewModel.Factory> { create(key) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    var isCommenting by rememberSaveable { mutableStateOf(false) }

    LifecycleResumeEffect(Unit) {
        viewModel.refresh()
        onPauseOrDispose {}
    }

    val entry = state.entry
    if (!state.isLoading && entry == null) {
        // The last thing anyone shared about it was taken back
        LaunchedEffect(Unit) { navigator.popTo { it != CircleTitleRoute(key) } }
        return
    }

    Scaffold(
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.library_type_circle),
                navigateUp = navigator::pop,
                scrollBehavior = scrollBehavior,
            )
        },
    ) { contentPadding ->
        if (entry == null) {
            LoadingScreen(Modifier.padding(contentPadding))
            return@Scaffold
        }
        LazyColumn(
            modifier = Modifier.fillMaxSize().imePadding(),
            contentPadding = contentPadding + PaddingValues(MaterialTheme.padding.medium),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium),
        ) {
            item(key = "title") { Heading(entry.title) }
            item(key = "read") {
                ReadButtons(
                    state = state,
                    title = entry.title,
                    onRead = {
                        scope.launch {
                            val chapter = viewModel.getChapterToRead()
                            if (chapter == null) {
                                context.toast(MR.strings.no_next_chapter)
                            } else {
                                context.startActivity(CircleReader.newIntent(context, chapter.mangaId, chapter.id))
                            }
                        }
                    },
                    onOpen = { navigator.push(MangaRoute(it)) },
                    onFind = {
                        scope.launch {
                            val id = viewModel.findOnSource()
                            if (id != null) {
                                navigator.push(MangaRoute(id, fromSource = true))
                            } else {
                                navigator.push(GlobalSearchRoute(entry.title.title))
                            }
                        }
                    },
                )
            }
            items(entry.shares, key = { "share-${it.member.id}" }) { Recommendation(it, state.members) }
            item(key = "status") {
                val mine = entry.readings.find { it.member.id == state.mineId }?.value?.status
                StatusPicker(selected = mine, onSelect = { viewModel.setStatus(if (it == mine) null else it) })
            }
            items(entry.readings, key = { "reading-${it.member.id}" }) { ReadingRow(it) }
            item(key = "discussion") {
                SectionTitle(MR.strings.circle_discussion)
                if (state.threads.isEmpty()) {
                    Text(
                        text = stringResource(MR.strings.circle_discussion_empty),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyLarge,
                    )
                }
                OutlinedButton(
                    onClick = { isCommenting = true },
                    modifier = Modifier.fillMaxWidth().padding(top = MaterialTheme.padding.small),
                ) {
                    Text(stringResource(MR.strings.circle_comment))
                }
            }
            items(state.threads.sortedBy { it.isResolved }, key = { it.id }) { thread ->
                CircleThreadCard(
                    thread = thread,
                    lock = thread.lockFor(state.progress, Clock.System.now()),
                    mineId = state.mineId,
                    actions = CircleThreadActions(
                        edit = viewModel::edit,
                        onOpen = { CircleReader.openThread(context, it, state.progress) },
                    ),
                )
            }
        }
        if (isCommenting) {
            CircleCommentSheet(
                title = entry.title,
                anchor = null,
                onSend = { viewModel.edit { comment(it) } },
                onDismissRequest = { isCommenting = false },
            )
        }
    }
}

@Composable
private fun SectionTitle(text: StringResource) {
    Text(
        text = stringResource(text),
        modifier = Modifier.semantics { heading() },
        style = MaterialTheme.typography.titleLarge,
    )
}

@Composable
private fun Heading(title: CircleTitle) {
    Row(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium)) {
        MangaCover.Book(
            data = title.cover,
            modifier = Modifier.width(104.dp),
            title = title.title,
            shape = MaterialTheme.shapes.small,
        )
        Column(verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.extraSmall)) {
            Text(text = title.title, style = MaterialTheme.typography.headlineSmall)
            title.author?.let { Text(text = it, style = MaterialTheme.typography.bodyLarge) }
            Text(
                text = stringResource(title.type.titleRes),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyMedium,
            )
        }
    }
}

@Composable
private fun ReadButtons(
    state: CircleTitleViewModel.State,
    title: CircleTitle,
    onRead: () -> Unit,
    onOpen: (Long) -> Unit,
    onFind: () -> Unit,
) {
    if (!state.hasLookedForCopy) return
    val copy = state.copy
    Column(modifier = Modifier.fillMaxWidth()) {
        when {
            copy != null -> {
                // A paper book has no pages here to write on
                if (copy.source != BookSourceIds.PAPER && state.progress.chapters.isNotEmpty()) {
                    Button(onClick = onRead, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(MR.strings.circle_read))
                    }
                }
                OutlinedButton(onClick = { onOpen(copy.id) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(MR.strings.circle_open_title))
                }
            }
            title.type == ContentType.Book -> Text(
                text = stringResource(MR.strings.circle_find_book),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyLarge,
            )
            else -> Button(onClick = onFind, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(MR.strings.circle_find_title))
            }
        }
    }
}

@Composable
private fun Recommendation(share: Authored<CircleShare>, members: List<CircleMember>) {
    Row(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
        MemberBadge(share.member)
        Column(verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.extraSmall)) {
            Text(
                text = stringResource(MR.strings.circle_recommended_by, share.member.name),
                style = MaterialTheme.typography.labelLarge,
            )
            val recipients = members.filter { it.id in share.value.recipients }
            val details = listOfNotNull(
                share.value.rating?.let { stringResource(MR.strings.circle_rating, it) },
                recipients.takeIf { it.isNotEmpty() }?.let { to ->
                    stringResource(MR.strings.circle_recommended_to, to.joinToString { it.name })
                },
            )
            if (details.isNotEmpty()) {
                Text(
                    text = details.joinToString(" · "),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
            if (share.value.note.isNotEmpty()) {
                Text(text = share.value.note, style = MaterialTheme.typography.bodyLarge)
            }
        }
    }
}

@Composable
private fun StatusPicker(selected: CircleStatus?, onSelect: (CircleStatus) -> Unit) {
    Column {
        SectionTitle(MR.strings.circle_my_status)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
            CircleStatus.entries.forEach { status ->
                FilterChip(
                    selected = status == selected,
                    onClick = { onSelect(status) },
                    label = { Text(stringResource(status.label)) },
                )
            }
        }
    }
}
