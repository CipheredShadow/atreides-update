package eu.kanade.tachiyomi.ui.circle

import android.content.Intent
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.circle.CircleContent
import eu.kanade.tachiyomi.util.system.toast
import mihon.core.navigation.CircleTitleRoute
import mihon.core.navigation.LocalNavigator
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.screens.LoadingScreen

/** The part of the library that is shared with friends. */
@Composable
fun CircleTab(contentPadding: PaddingValues) {
    val context = LocalContext.current
    val navigator = LocalNavigator.current
    val viewModel = metroViewModel<CircleViewModel>()
    val state by viewModel.state.collectAsStateWithLifecycle()
    LifecycleResumeEffect(Unit) {
        viewModel.refresh()
        onPauseOrDispose {}
    }
    LaunchedEffect(Unit) {
        viewModel.events.collect { event ->
            when (event) {
                is CircleViewModel.Event.Message -> context.toast(event.text)
                is CircleViewModel.Event.SendInvitation -> {
                    val intent = Intent(Intent.ACTION_SEND)
                        .setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, context.stringResource(MR.strings.circle_invite_text, event.text))
                    context.startActivity(Intent.createChooser(intent, null))
                }
            }
        }
    }

    if (state.isLoading) {
        LoadingScreen(Modifier.padding(contentPadding))
        return
    }
    CircleContent(
        state = state,
        viewModel = viewModel,
        contentPadding = contentPadding,
        onOpenTitle = { navigator.push(CircleTitleRoute(it)) },
        onOpenThread = { thread ->
            val progress = state.progress[thread.comment.value.title.key] ?: CircleProgress.None
            CircleReader.openThread(context, thread, progress)
        },
    )
}
