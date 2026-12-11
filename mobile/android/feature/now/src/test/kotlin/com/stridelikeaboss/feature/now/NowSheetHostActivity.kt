package com.stridelikeaboss.feature.now

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.ComposeView
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.Lazy

/** Shows Now's sheets from a view model the activity keeps across a recreation, as MainActivity does. */
class NowSheetHostActivity : ComponentActivity() {
    val viewModel: NowViewModel by lazy { ViewModelProvider(this, FACTORY)[NowViewModel::class.java] }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(
            ComposeView(this).apply {
                setContent {
                    StrideTheme {
                        val state by viewModel.uiState.collectAsStateWithLifecycle()
                        NowSheetHost(state, viewModel::updateDraft, viewModel::sendReply, viewModel::dismissSheet)
                    }
                }
            }
        )
    }

    private companion object {
        val FACTORY = viewModelFactory {
            initializer { NowViewModel(Lazy { FakeDecisions() }, Lazy { FakeTaskActions() }, FIXED_CLOCK) }
        }
    }
}
