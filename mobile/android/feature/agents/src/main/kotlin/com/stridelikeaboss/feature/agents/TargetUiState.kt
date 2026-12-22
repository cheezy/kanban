package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import java.time.Instant

/** What the Target screen shows of the target [targetId]; it is offline while the network is down or the last request failed. */
@Immutable
internal data class TargetUiState(
    val targetId: Int? = null,
    val target: TargetDetailContent? = null,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    /** The server answered 404: the target is gone or the person may not view it. */
    val gone: Boolean = false,
    /** A pull to refresh is asking again. */
    val refreshing: Boolean = false
) {
    /** The fetch time the offline banner names, or null when the screen is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { !online || lastLoadFailed }

    val content: TargetScreenContent
        get() = when {
            target != null -> TargetScreenContent.TARGET
            gone -> TargetScreenContent.NOT_FOUND
            lastLoadFailed -> TargetScreenContent.NOTHING_SAVED
            else -> TargetScreenContent.LOADING
        }

    /** Neither the target nor a 404 shows yet, so a saved copy may. */
    val awaitsAnswer: Boolean get() = target == null && !gone

    /** The top bar's web button shows only over a target the person may view. */
    val canOpenOnWeb: Boolean get() = target != null

    /** This state on the screen of [id]: a fresh one until the view model has opened it. */
    fun shownFor(id: Int): TargetUiState = if (targetId == id) this else TargetUiState(targetId = id)
}

/** What fills the Target screen. */
internal enum class TargetScreenContent {
    /** The first answer is on its way. */
    LOADING,

    /** The request failed, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** This target can't be opened, with Show Goals. */
    NOT_FOUND,
    TARGET
}

/** What the Target screen asks the shell to do once. */
internal sealed interface TargetEffect {
    data class OpenGoal(val goalId: Int) : TargetEffect

    data class OpenOnWeb(val targetId: Int) : TargetEffect

    data object ShowGoals : TargetEffect
}
