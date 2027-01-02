package eu.kanade.presentation.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource

/** Lets the user in with an invitation, or start the Circle on a server of their own. */
@Composable
fun JoinCircle(
    isBusy: Boolean,
    onJoin: (invitation: String, name: String) -> Unit,
    onSetUp: (address: String, key: String, name: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    var name by rememberSaveable { mutableStateOf("") }
    var isOwner by rememberSaveable { mutableStateOf(false) }
    // Neither is saved with the state of the page, as whoever has one of them gets in
    var invitation by remember { mutableStateOf("") }
    val key = remember { TextFieldState() }
    var address by rememberSaveable { mutableStateOf("") }

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium)) {
        Text(
            text = stringResource(MR.strings.circle_join_title),
            modifier = Modifier.semantics { heading() },
            style = MaterialTheme.typography.headlineSmall,
        )
        Text(
            text = stringResource(if (isOwner) MR.strings.circle_set_up_info else MR.strings.circle_join_info),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyLarge,
        )
        OutlinedTextField(
            value = name,
            onValueChange = { name = it.take(MAX_MEMBER_NAME) },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(stringResource(MR.strings.circle_your_name)) },
            singleLine = true,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
        )
        if (isOwner) {
            OutlinedTextField(
                value = address,
                onValueChange = { address = it },
                modifier = Modifier.fillMaxWidth(),
                label = { Text(stringResource(MR.strings.circle_address)) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
            )
            OutlinedSecureTextField(
                state = key,
                modifier = Modifier.fillMaxWidth(),
                label = { Text(stringResource(MR.strings.circle_key)) },
            )
        } else {
            OutlinedTextField(
                value = invitation,
                onValueChange = { invitation = it },
                modifier = Modifier.fillMaxWidth(),
                label = { Text(stringResource(MR.strings.circle_invitation)) },
                maxLines = 3,
            )
        }
        Button(
            onClick = { if (isOwner) onSetUp(address, key.text.toString(), name) else onJoin(invitation, name) },
            modifier = Modifier.fillMaxWidth(),
            enabled = !isBusy && name.isNotBlank() &&
                if (isOwner) address.isNotBlank() && key.text.isNotBlank() else invitation.isNotBlank(),
        ) {
            Text(stringResource(if (isOwner) MR.strings.circle_set_up else MR.strings.circle_join))
        }
        TextButton(onClick = { isOwner = !isOwner }, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(if (isOwner) MR.strings.circle_have_invitation else MR.strings.circle_start_own))
        }
    }
}
