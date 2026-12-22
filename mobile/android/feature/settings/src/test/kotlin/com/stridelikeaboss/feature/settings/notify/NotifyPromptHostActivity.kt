package com.stridelikeaboss.feature.settings.notify

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.compose.ui.platform.ComposeView
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.Lazy

/** Shows the prompt from a view model the activity keeps across a recreation, as MainActivity does. */
class NotifyPromptHostActivity : ComponentActivity() {
    private val fakes = viewModelFactory {
        initializer {
            val settings = FakeNotificationSettings()
            val push = FakePush()
            val access = FakeAccess(asksPermission = asksPermission)
            Hosted(
                NotifyPromptViewModel(
                    Lazy { NotifyServices(settings, push, FakeAnswers(), access) { "Europe/London" } }
                ),
                settings,
                push
            )
        }
    }

    internal val hosted: Hosted by lazy { ViewModelProvider(this, fakes)[Hosted::class.java] }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(
            ComposeView(this).apply {
                setContent { StrideTheme { NotifyPromptRoute(hosted.viewModel) } }
            }
        )
    }

    /** The prompt's view model with the fakes under it, kept together so a test can read both after a recreation. */
    internal class Hosted(
        val viewModel: NotifyPromptViewModel,
        val settings: FakeNotificationSettings,
        val push: FakePush
    ) : ViewModel()

    internal companion object {
        /** Whether the device asks for the permission, as Android 13 does; a test sets it before the activity starts. */
        var asksPermission = true
    }
}
