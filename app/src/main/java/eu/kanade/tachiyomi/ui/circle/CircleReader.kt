package eu.kanade.tachiyomi.ui.circle

import android.content.Context
import android.content.Intent
import eu.kanade.tachiyomi.ui.reader.ReaderActivity
import eu.kanade.tachiyomi.util.system.toast
import tachiyomi.domain.circle.model.CircleThread
import tachiyomi.domain.circle.service.CircleProgress
import tachiyomi.i18n.MR

/** Opens the readers with what friends wrote in them. Opened in any other way, they know nothing of the Circle. */
object CircleReader {

    const val IS_ON = "circle"
    const val COMMENT = "circle_comment"

    /** @param thread the conversation to open the chapter at, or null for where it was left. */
    fun newIntent(context: Context, mangaId: Long, chapterId: Long, thread: CircleThread? = null): Intent {
        val intent = ReaderActivity.newIntent(context, mangaId, chapterId).putExtra(IS_ON, true)
        if (thread == null) return intent
        thread.comment.value.anchor?.page?.let { intent.putExtra("page_index", it.index) }
        return intent.putExtra(COMMENT, thread.id)
    }

    /** Opens the place [thread] is about in the user's own copy, or says that it isn't there. */
    fun openThread(context: Context, thread: CircleThread, progress: CircleProgress) {
        val chapter = thread.comment.value.anchor?.let(progress::chaptersAt)?.firstOrNull()
        if (chapter == null) {
            context.toast(MR.strings.circle_chapter_missing)
        } else {
            context.startActivity(newIntent(context, chapter.mangaId, chapter.id, thread))
        }
    }

    /** For when one reader hands over to the other. */
    fun copyExtras(from: Intent, to: Intent): Intent {
        from.getStringExtra(COMMENT)?.let { to.putExtra(COMMENT, it) }
        return to.putExtra(IS_ON, from.getBooleanExtra(IS_ON, false))
    }
}
