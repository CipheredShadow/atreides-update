package eu.kanade.presentation.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.components.relativeDateText
import eu.kanade.presentation.util.formatChapterNumber
import kotlinx.datetime.TimeZone
import kotlinx.datetime.atStartOfDayIn
import kotlinx.datetime.toLocalDateTime
import tachiyomi.domain.circle.model.CircleAnchor
import tachiyomi.domain.circle.model.CircleComment
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.model.MAX_CIRCLE_TEXT
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import java.util.UUID
import kotlin.time.Clock
import kotlin.time.Instant

private enum class Opening { Now, AfterChapter, OnDate }

/** Writes a comment, on [anchor] or on the whole title without one. */
@Composable
fun CircleCommentSheet(
    title: CircleTitle,
    anchor: CircleAnchor?,
    onSend: (CircleComment) -> Unit,
    onDismissRequest: () -> Unit,
) {
    var text by rememberSaveable { mutableStateOf("") }
    var opening by rememberSaveable { mutableStateOf(Opening.Now) }
    var chapter by rememberSaveable {
        mutableStateOf(anchor?.chapterNumber?.takeIf { it >= 0 }?.let(::formatChapterNumber).orEmpty())
    }
    var dateMillis by rememberSaveable { mutableStateOf<Long?>(null) }
    var isPickingDate by rememberSaveable { mutableStateOf(false) }

    val opensAfterChapter = chapter.replace(',', '.').toDoubleOrNull()?.takeIf { opening == Opening.AfterChapter }
    val opensOn = dateMillis?.takeIf { opening == Opening.OnDate }?.let(Instant::fromEpochMilliseconds)
    val isComplete = when (opening) {
        Opening.Now -> true
        Opening.AfterChapter -> opensAfterChapter != null
        Opening.OnDate -> opensOn != null
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            modifier = Modifier
                .verticalScroll(rememberScrollState())
                .imePadding()
                .padding(MaterialTheme.padding.large),
            verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium),
        ) {
            Text(
                text = stringResource(MR.strings.circle_comment),
                modifier = Modifier.semantics { heading() },
                style = MaterialTheme.typography.titleLarge,
            )
            anchor?.text?.let {
                Text(
                    text = it.quote,
                    fontStyle = FontStyle.Italic,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
            val focus = remember { FocusRequester() }
            OutlinedTextField(
                value = text,
                onValueChange = { text = it.take(MAX_CIRCLE_TEXT) },
                modifier = Modifier.fillMaxWidth().focusRequester(focus),
                label = { Text(stringResource(MR.strings.circle_comment_label)) },
                minLines = 2,
                maxLines = 6,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            )
            LaunchedEffect(Unit) { focus.requestFocus() }

            Text(text = stringResource(MR.strings.circle_opening), style = MaterialTheme.typography.labelLarge)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
                FilterChip(
                    selected = opening == Opening.Now,
                    onClick = { opening = Opening.Now },
                    label = {
                        val label = when {
                            anchor == null -> MR.strings.circle_opening_now
                            anchor.isWholeChapter && title.type != ContentType.Book -> MR.strings.circle_opening_read
                            else -> MR.strings.circle_opening_there
                        }
                        Text(stringResource(label))
                    },
                )
                if (title.type != ContentType.Book) {
                    FilterChip(
                        selected = opening == Opening.AfterChapter,
                        onClick = { opening = Opening.AfterChapter },
                        label = { Text(stringResource(MR.strings.circle_opening_chapter)) },
                    )
                }
                FilterChip(
                    selected = opening == Opening.OnDate,
                    onClick = {
                        opening = Opening.OnDate
                        isPickingDate = true
                    },
                    label = {
                        Text(
                            opensOn?.let { stringResource(MR.strings.circle_opens_on, relativeDateText(it)) }
                                ?: stringResource(MR.strings.circle_opening_date),
                        )
                    },
                )
            }
            if (opening == Opening.AfterChapter) {
                OutlinedTextField(
                    value = chapter,
                    onValueChange = { chapter = it },
                    label = { Text(stringResource(MR.strings.circle_chapter_number)) },
                    isError = chapter.isNotEmpty() && opensAfterChapter == null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                )
            }
            Button(
                onClick = {
                    onSend(
                        CircleComment(
                            id = UUID.randomUUID().toString(),
                            title = title,
                            text = text.trim(),
                            anchor = anchor,
                            opensAfterChapter = opensAfterChapter,
                            opensOn = opensOn,
                            writtenAt = Clock.System.now(),
                        ),
                    )
                    onDismissRequest()
                },
                modifier = Modifier.fillMaxWidth(),
                enabled = text.isNotBlank() && isComplete,
            ) {
                Text(stringResource(MR.strings.circle_send))
            }
        }
    }

    if (isPickingDate) {
        OpeningDateDialog(
            onPick = { dateMillis = it.toEpochMilliseconds() },
            onDismissRequest = { isPickingDate = false },
        )
    }
}

@Composable
private fun OpeningDateDialog(onPick: (Instant) -> Unit, onDismissRequest: () -> Unit) {
    // The picker counts days in UTC
    fun dayOf(utcMillis: Long) = Instant.fromEpochMilliseconds(utcMillis)
        .toLocalDateTime(TimeZone.UTC).date.atStartOfDayIn(TimeZone.currentSystemDefault())

    val pickerState = rememberDatePickerState(
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = dayOf(utcTimeMillis) > Clock.System.now()
        },
    )
    val picked = pickerState.selectedDateMillis
    DatePickerDialog(
        onDismissRequest = onDismissRequest,
        confirmButton = {
            TextButton(
                onClick = {
                    picked?.let { onPick(dayOf(it)) }
                    onDismissRequest()
                },
                enabled = picked != null,
            ) {
                Text(stringResource(MR.strings.action_ok))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    ) {
        DatePicker(state = pickerState)
    }
}
