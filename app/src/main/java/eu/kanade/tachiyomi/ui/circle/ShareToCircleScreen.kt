package eu.kanade.tachiyomi.ui.circle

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
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactory
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactoryKey
import dev.zacsweers.metrox.viewmodel.assistedMetroViewModel
import eu.kanade.presentation.components.AppBar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import mihon.core.metro.AppCoroutineScope
import mihon.core.navigation.CircleTitleRoute
import mihon.core.navigation.LocalNavigator
import tachiyomi.domain.circle.interactor.EditCircle
import tachiyomi.domain.circle.interactor.GetCircle
import tachiyomi.domain.circle.model.Circle
import tachiyomi.domain.circle.model.CircleShare
import tachiyomi.domain.circle.model.CircleTitle
import tachiyomi.domain.circle.model.MAX_CIRCLE_TEXT
import tachiyomi.domain.circle.model.toCircleTitle
import tachiyomi.domain.manga.interactor.GetManga
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.SliderItem
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen
import kotlin.time.Clock

@Composable
fun ShareToCircleScreen(mangaId: Long) {
    val navigator = LocalNavigator.current
    val viewModel = assistedMetroViewModel<ShareToCircleViewModel, ShareToCircleViewModel.Factory> { create(mangaId) }
    val state by viewModel.state.collectAsStateWithLifecycle()

    Scaffold(
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.circle_share),
                navigateUp = navigator::pop,
                scrollBehavior = scrollBehavior,
            )
        },
    ) { contentPadding ->
        val title = state.title
        val circle = state.circle
        val modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(contentPadding)
            .imePadding()
            .padding(MaterialTheme.padding.medium)
        when {
            title == null -> LoadingScreen(Modifier.padding(contentPadding))
            circle == null -> Text(
                text = stringResource(MR.strings.circle_join_first),
                modifier = modifier,
                style = MaterialTheme.typography.bodyLarge,
            )
            else -> ShareForm(
                title = title,
                circle = circle,
                onShare = { share ->
                    viewModel.edit { share(share) }
                    navigator.pop()
                    navigator.push(CircleTitleRoute(title.key))
                },
                onUnshare = {
                    viewModel.edit { unshare(title.key) }
                    navigator.pop()
                },
                modifier = modifier,
            )
        }
    }
}

@Composable
private fun ShareForm(
    title: CircleTitle,
    circle: Circle,
    onShare: (CircleShare) -> Unit,
    onUnshare: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val before = circle.mine.shares.find { it.title.key == title.key }
    var note by rememberSaveable { mutableStateOf(before?.note.orEmpty()) }
    var rating by rememberSaveable { mutableIntStateOf(before?.rating ?: 0) }
    var recipients by rememberSaveable { mutableStateOf(before?.recipients.orEmpty().toList()) }

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(MaterialTheme.padding.medium)) {
        Text(text = title.title, style = MaterialTheme.typography.headlineSmall)
        OutlinedTextField(
            value = note,
            onValueChange = { note = it.take(MAX_CIRCLE_TEXT) },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(stringResource(MR.strings.circle_share_note)) },
            minLines = 3,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
        )
        SliderItem(
            value = rating,
            valueRange = 0..MAX_RATING,
            label = stringResource(MR.strings.circle_share_rating),
            onChange = { rating = it },
            valueString = if (rating == 0) {
                stringResource(MR.strings.circle_share_no_rating)
            } else {
                stringResource(MR.strings.circle_rating, rating)
            },
        )
        if (circle.friends.isNotEmpty()) {
            Column {
                Text(text = stringResource(MR.strings.circle_share_for), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(MaterialTheme.padding.small)) {
                    FilterChip(
                        selected = recipients.isEmpty(),
                        onClick = { recipients = emptyList() },
                        label = { Text(stringResource(MR.strings.circle_share_everyone)) },
                    )
                    circle.friends.filter { it.member.isActive }.forEach { (friend) ->
                        val isChosen = friend.id in recipients
                        FilterChip(
                            selected = isChosen,
                            onClick = { recipients = if (isChosen) recipients - friend.id else recipients + friend.id },
                            label = { Text(friend.name) },
                        )
                    }
                }
            }
        }
        Button(
            onClick = {
                onShare(
                    CircleShare(
                        title = title,
                        note = note.trim(),
                        rating = rating.takeIf { it > 0 },
                        recipients = recipients.toSet(),
                        sharedAt = before?.sharedAt ?: Clock.System.now(),
                    ),
                )
            },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text(stringResource(if (before == null) MR.strings.action_share else MR.strings.action_save))
        }
        if (before != null) {
            TextButton(onClick = onUnshare, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(MR.strings.circle_unshare))
            }
        }
    }
}

private const val MAX_RATING = 10

@AssistedInject
class ShareToCircleViewModel(
    @Assisted private val mangaId: Long,
    @AppCoroutineScope private val appScope: CoroutineScope,
    getCircle: GetCircle,
    getManga: GetManga,
    private val editCircle: EditCircle,
) : ViewModel() {

    @AssistedFactory
    @ManualViewModelAssistedFactoryKey
    @ContributesIntoMap(AppScope::class)
    fun interface Factory : ManualViewModelAssistedFactory {
        fun create(@Assisted mangaId: Long): ShareToCircleViewModel
    }

    val state: StateFlow<State>
        field = MutableStateFlow(State())

    init {
        viewModelScope.launch {
            combine(getCircle.subscribe(), getManga.subscribe(mangaId)) { circle, manga ->
                State(manga.toCircleTitle(), circle)
            }.collect { state.value = it }
        }
    }

    fun edit(block: suspend EditCircle.() -> Unit) {
        appScope.launch { editCircle.block() }
    }

    @Immutable
    data class State(val title: CircleTitle? = null, val circle: Circle? = null)
}
