package com.stridelikeaboss.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.stridelikeaboss.app.update.openStore
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.hilt.android.AndroidEntryPoint

/**
 * The app's single activity. Until the first screens arrive it shows the
 * placeholder, or the Update required screen once the server refuses this version.
 */
@AndroidEntryPoint
internal class MainActivity : ComponentActivity() {
    private val app: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val state by app.uiState.collectAsStateWithLifecycle()
            StrideTheme {
                StrideApp(state = state, onOpenStore = { link -> openStore(link) })
            }
        }
    }
}
