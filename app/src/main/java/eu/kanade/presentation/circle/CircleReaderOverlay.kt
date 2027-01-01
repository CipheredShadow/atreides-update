package eu.kanade.presentation.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.tachiyomi.ui.circle.CircleReaderViewModel
import eu.kanade.tachiyomi.ui.circle.CircleReaderViewModel.Sheet
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Group
import tachiyomi.domain.circle.service.lockFor
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import kotlin.time.Clock

/** Shows how much friends wrote on the [place] on screen, and opens it. */
@Composable
fun CircleReaderButton(
    state: CircleReaderViewModel.State,
    place: Sheet.Place,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val count = state.threadsAt(place).count { !it.isResolved }
    FilledTonalButton(
        onClick = onClick,
        modifier = modifier,
        contentPadding = PaddingValues(horizontal = MaterialTheme.padding.medium),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
            Icon(MaterialSymbols.Rounded.Group, contentDescription = null)
            Text(
                if (count == 0) {
                    stringResource(MR.strings.circle_comment)
                } else {
                    pluralStringResource(MR.plurals.circle_comments, count, count)
                },
            )
        }
    }
}

/** What a reader shows over the page while it was opened through the Circle. */
@Composable
fun CircleReaderSheets(state: CircleReaderViewModel.State, viewModel: CircleReaderViewModel) {
    val title = state.title ?: return
    val onDismissRequest = { viewModel.show(null) }
    val actions = CircleThreadActions(edit = viewModel::edit)
    when (val sheet = state.sheet) {
        is Sheet.Compose -> CircleCommentSheet(
            title = title,
            anchor = sheet.anchor,
            onSend = { viewModel.edit { comment(it) } },
            onDismissRequest = onDismissRequest,
        )
        is Sheet.Single -> ThreadsSheet(state, actions, sheet, onDismissRequest)
        is Sheet.Place -> ThreadsSheet(state, actions, sheet, onDismissRequest) {
            if (sheet.page != null) {
                FilledTonalButton(
                    onClick = { viewModel.composeOnPage(sheet) },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(stringResource(MR.strings.circle_comment_page))
                }
            }
            OutlinedButton(
                onClick = { viewModel.compose(sheet.chapterId) },
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(stringResource(MR.strings.circle_comment_chapter))
            }
        }
        null -> Unit
    }
}

@Composable
private fun ThreadsSheet(
    state: CircleReaderViewModel.State,
    actions: CircleThreadActions,
    sheet: Sheet,
    onDismissRequest: () -> Unit,
    buttons: @Composable ColumnScope.() -> Unit = {},
) {
    val threads = when (sheet) {
        is Sheet.Place -> state.threadsAt(sheet)
        is Sheet.Single -> state.threads.filter { it.id == sheet.threadId }
        is Sheet.Compose -> emptyList()
    }
    // The rest of a chapter in one piece can still be ahead, unlike the page or the words that were tapped
    val isAtPlace = sheet !is Sheet.Place || sheet.page != null
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        LazyColumn(
            modifier = Modifier.imePadding(),
            contentPadding = PaddingValues(MaterialTheme.padding.medium),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium),
        ) {
            item(key = "title") {
                Text(
                    text = stringResource(MR.strings.library_type_circle),
                    modifier = Modifier.semantics { heading() },
                    style = MaterialTheme.typography.titleLarge,
                )
            }
            if (threads.isEmpty()) {
                item(key = "empty") { Text(stringResource(MR.strings.circle_no_comments_here)) }
            }
            items(threads, key = { it.id }) { thread ->
                CircleThreadCard(
                    thread = thread,
                    lock = thread.lockFor(state.progress, Clock.System.now(), isAtPlace),
                    mineId = state.mineId,
                    actions = actions,
                )
            }
            item(key = "buttons") {
                Column(verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small), content = buttons)
            }
        }
    }
}
