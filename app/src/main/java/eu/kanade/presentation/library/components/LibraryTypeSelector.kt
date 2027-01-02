package eu.kanade.presentation.library.components

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.util.libraryTitleRes
import tachiyomi.domain.manga.model.ContentType
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource

/**
 * The parts of the library, named like the parts of a book.
 *
 * @param selected null while the part shared with friends is open.
 * @param onSelect told null for the part shared with friends.
 */
@Composable
fun LibraryTypeSelector(
    selected: ContentType?,
    onSelect: (ContentType?) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium),
    ) {
        (ContentType.entries + null).forEach { type ->
            val isSelected = type == selected
            val bringIntoViewRequester = remember { BringIntoViewRequester() }
            LaunchedEffect(isSelected) {
                if (isSelected) bringIntoViewRequester.bringIntoView()
            }
            Column(
                modifier = Modifier
                    .bringIntoViewRequester(bringIntoViewRequester)
                    .selectable(selected = isSelected, role = Role.Tab, onClick = { onSelect(type) })
                    .padding(vertical = MaterialTheme.padding.small),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = stringResource(type?.libraryTitleRes ?: MR.strings.library_type_circle),
                    color = if (isSelected) {
                        MaterialTheme.colorScheme.onSurface
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    maxLines = 1,
                    style = MaterialTheme.typography.titleLarge,
                )
                Box(
                    modifier = Modifier
                        .padding(top = 4.dp)
                        .width(28.dp)
                        .height(4.dp)
                        .background(
                            color = if (isSelected) MaterialTheme.colorScheme.tertiary else Color.Transparent,
                            shape = CircleShape,
                        ),
                )
            }
        }
    }
}
