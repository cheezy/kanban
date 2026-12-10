package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.UpdateRequired as RefusedVersion

/** Whether the server still takes this version of the app. */
internal sealed interface AppUiState {
    /** It does: the root shows what the sign-in decides. */
    data object UpToDate : AppUiState

    /** The server refused this version; [storeLink] is where to get the update. */
    data class UpdateRequired(val storeLink: String) : AppUiState

    companion object {
        fun of(refused: RefusedVersion?): AppUiState = when (refused) {
            null -> UpToDate
            else -> UpdateRequired(refused.storeLink)
        }
    }
}
