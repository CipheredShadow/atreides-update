package eu.kanade.presentation.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.util.formatChapterNumber
import tachiyomi.domain.circle.model.Authored
import tachiyomi.domain.circle.model.CircleReading
import tachiyomi.domain.circle.model.CircleStatus
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource

const val MAX_MEMBER_NAME = 30

val CircleStatus.label: StringResource
    get() = when (this) {
        CircleStatus.Interested -> MR.strings.circle_status_interested
        CircleStatus.Planned -> MR.strings.circle_status_planned
        CircleStatus.Reading -> MR.strings.circle_status_reading
        CircleStatus.Completed -> MR.strings.circle_status_completed
        CircleStatus.Dropped -> MR.strings.circle_status_dropped
    }

/** Where someone is with a title: the chapter while they read it, and otherwise what they plan or made of it. */
@Composable
fun CircleReading.positionText(): String {
    val readChapter = chapter
    val readPercent = percent
    return when {
        status != CircleStatus.Reading -> stringResource(status.label)
        readChapter != null -> stringResource(MR.strings.display_mode_chapter, formatChapterNumber(readChapter))
        readPercent != null && readPercent > 0 -> stringResource(MR.strings.chapter_progress_percent, readPercent)
        else -> stringResource(status.label)
    }
}

@Composable
fun ReadingRow(reading: Authored<CircleReading>, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MemberBadge(reading.member, size = 24.dp)
        Text(
            text = reading.member.name,
            modifier = Modifier.weight(1f),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.bodyMedium,
        )
        Text(
            text = reading.value.positionText(),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium,
        )
    }
}
