package eu.kanade.presentation.circle

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import eu.kanade.presentation.components.relativeDateText
import eu.kanade.tachiyomi.data.circle.CircleDevices
import eu.kanade.tachiyomi.ui.circle.CircleViewModel
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleMember
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import kotlin.time.Instant

private const val MAX_MEMBERS = 5

private sealed interface Question {
    data object Rename : Question
    data object Leave : Question
    data object LogOut : Question
    data class Remove(val member: CircleMember) : Question
}

/** Who belongs to the Circle, with what the user may change about it. */
@Composable
fun CircleMembers(circle: Circle, state: CircleViewModel.State, viewModel: CircleViewModel) {
    val mine = circle.mine.member
    val active = circle.members.filter { it.isActive }
    var question by remember { mutableStateOf<Question?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
        Heading(stringResource(MR.strings.circle_members))
        active.forEach { member ->
            Row(
                horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                MemberBadge(member)
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = if (member == mine) stringResource(MR.strings.circle_you, member.name) else member.name,
                        style = MaterialTheme.typography.bodyLarge,
                    )
                    if (member.isOwner) Detail(stringResource(MR.strings.circle_owner))
                }
                if (member == mine) {
                    TextButton(onClick = { question = Question.Rename }) {
                        Text(stringResource(MR.strings.action_edit))
                    }
                } else if (mine.isOwner) {
                    TextButton(onClick = { question = Question.Remove(member) }) {
                        Text(stringResource(MR.strings.action_remove))
                    }
                }
            }
        }
        if (mine.isOwner && active.size < MAX_MEMBERS) {
            Button(onClick = { viewModel.invite() }, modifier = Modifier.fillMaxWidth(), enabled = !state.isBusy) {
                Text(stringResource(MR.strings.circle_invite))
            }
            Detail(stringResource(MR.strings.circle_invite_info))
        }
        val devices = state.devices
        if (devices == null) {
            OutlinedButton(
                onClick = { viewModel.openDevices() },
                modifier = Modifier.fillMaxWidth(),
                enabled = !state.isBusy,
            ) {
                Text(stringResource(MR.strings.circle_devices))
            }
        } else {
            Devices(devices, circle, state.isBusy, viewModel)
        }
        TextButton(onClick = { question = Question.LogOut }, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(MR.strings.circle_log_out))
        }
        if (!mine.isOwner) {
            TextButton(onClick = { question = Question.Leave }, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(MR.strings.circle_leave))
            }
        }
    }

    val onDismissRequest = { question = null }
    when (val current = question) {
        is Question.Rename -> RenameDialog(mine.name, { viewModel.edit { rename(it) } }, onDismissRequest)
        is Question.Leave -> ConfirmDialog(
            text = stringResource(MR.strings.circle_leave_confirm),
            action = stringResource(MR.strings.circle_leave),
            onConfirm = { viewModel.leave() },
            onDismissRequest = onDismissRequest,
        )
        is Question.LogOut -> ConfirmDialog(
            text = stringResource(
                if (mine.isOwner) MR.strings.circle_log_out_owner_confirm else MR.strings.circle_log_out_confirm,
            ),
            action = stringResource(MR.strings.circle_log_out),
            onConfirm = { viewModel.logOut() },
            onDismissRequest = onDismissRequest,
        )
        is Question.Remove -> ConfirmDialog(
            text = stringResource(MR.strings.circle_remove_confirm, current.member.name),
            action = stringResource(MR.strings.action_remove),
            onConfirm = { viewModel.removeMember(current.member.id) },
            onDismissRequest = onDismissRequest,
        )
        null -> Unit
    }
}

@Composable
private fun Devices(devices: CircleDevices, circle: Circle, isBusy: Boolean, viewModel: CircleViewModel) {
    val names = circle.members.associate { it.id to it.name }
    Heading(stringResource(MR.strings.circle_devices))
    devices.devices.forEach { device ->
        Entry(
            title = device.device,
            detail = if (device.isThis) {
                stringResource(MR.strings.circle_this_device)
            } else {
                val since = relativeDateText(Instant.fromEpochMilliseconds(device.since))
                stringResource(MR.strings.circle_device_since, names[device.member].orEmpty(), since)
            },
            action = stringResource(MR.strings.circle_sign_out_device).takeIf { !device.isThis },
            isEnabled = !isBusy,
            onClick = { viewModel.signOutDevice(device.id) },
        )
    }
    devices.invites.forEach { invite ->
        val member = invite.member
        Entry(
            title = if (member == null) {
                stringResource(MR.strings.circle_open_invitation)
            } else {
                stringResource(MR.strings.circle_open_device_invitation, names[member].orEmpty())
            },
            detail = stringResource(
                MR.strings.circle_invitation_until,
                relativeDateText(Instant.fromEpochMilliseconds(invite.expiresAt)),
            ),
            action = stringResource(MR.strings.circle_unshare),
            isEnabled = !isBusy,
            onClick = { viewModel.revokeInvite(invite.id) },
        )
    }
    if (circle.mine.member.isOwner) {
        Detail(stringResource(MR.strings.circle_add_device_info))
        circle.members.forEach { member ->
            OutlinedButton(
                onClick = { viewModel.invite(member.id) },
                modifier = Modifier.fillMaxWidth(),
                enabled = !isBusy,
            ) {
                val label = if (member.isActive) MR.strings.circle_add_device else MR.strings.circle_invite_back
                Text(stringResource(label, member.name))
            }
        }
    }
}

@Composable
private fun Entry(title: String, detail: String, action: String?, isEnabled: Boolean, onClick: () -> Unit) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(text = title, style = MaterialTheme.typography.bodyLarge)
            Detail(detail)
        }
        if (action != null) TextButton(onClick = onClick, enabled = isEnabled) { Text(action) }
    }
}

@Composable
private fun Heading(text: String) {
    Text(
        text = text,
        modifier = Modifier.semantics { heading() },
        style = MaterialTheme.typography.titleLarge,
    )
}

@Composable
private fun Detail(text: String) {
    Text(
        text = text,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        style = MaterialTheme.typography.bodyMedium,
    )
}

@Composable
private fun RenameDialog(current: String, onRename: (String) -> Unit, onDismissRequest: () -> Unit) {
    var name by rememberSaveable { mutableStateOf(current) }
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(stringResource(MR.strings.circle_rename)) },
        text = {
            OutlinedTextField(
                value = name,
                onValueChange = { name = it.take(MAX_MEMBER_NAME) },
                label = { Text(stringResource(MR.strings.circle_your_name)) },
                singleLine = true,
            )
        },
        confirmButton = {
            TextButton(
                onClick = {
                    onRename(name)
                    onDismissRequest()
                },
                enabled = name.isNotBlank(),
            ) {
                Text(stringResource(MR.strings.action_save))
            }
        },
        dismissButton = { TextButton(onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}

@Composable
private fun ConfirmDialog(text: String, action: String, onConfirm: () -> Unit, onDismissRequest: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismissRequest,
        text = { Text(text) },
        confirmButton = {
            TextButton(
                onClick = {
                    onConfirm()
                    onDismissRequest()
                },
            ) {
                Text(action)
            }
        },
        dismissButton = { TextButton(onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}
