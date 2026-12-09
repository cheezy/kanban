package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.UpdateRequired as RefusedVersion

/** What the app's root shows. */
internal sealed interface AppUiState {
    /** The app, until its first screens arrive. */
    data object Placeholder : AppUiState

    /** The server refused this version; [storeLink] is where to get the update. */
    data class UpdateRequired(val storeLink: String) : AppUiState

    companion object {
        fun of(refused: RefusedVersion?): AppUiState = when (refused) {
            null -> Placeholder
            else -> UpdateRequired(refused.storeLink)
        }
    }
}
