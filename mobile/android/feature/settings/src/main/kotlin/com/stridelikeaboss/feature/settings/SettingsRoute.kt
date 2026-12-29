package com.stridelikeaboss.feature.settings

import androidx.activity.compose.BackHandler
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** Opens what Settings leads to, all of it outside this module. */
public interface SettingsNavigator {
    /** Leaves Settings for the screen under it. */
    public fun back()

    /** Opens Android's own notification settings of the app, where each event has its sound. */
    public fun openNotificationSettings()

    /** Opens the web's list of the person's devices. */
    public fun openDevices()

    /** Opens the web's privacy policy, which reads without signing in. */
    public fun openPrivacyPolicy()

    /** Opens the web page the person deletes their account on. */
    public fun openDeleteAccount()
}

/** Settings over [viewModel], a screen of its own with its bar, which leads on through [navigator]. */
@Composable
public fun SettingsRoute(viewModel: SettingsViewModel, navigator: SettingsNavigator) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val leads by rememberUpdatedState(navigator)
    val context = LocalContext.current
    var clock by remember(context) { mutableStateOf(SettingsClock.of(context)) }
    // Read again on each return: Android tells an app nothing when the person changes these.
    LifecycleResumeEffect(context) {
        clock = SettingsClock.of(context)
        onPauseOrDispose {}
    }
    val actions = remember(viewModel) {
        SettingsActions(
            back = { leads.back() },
            change = viewModel::change,
            open = viewModel::open,
            closeDialog = viewModel::closeDialog,
            closeNotice = viewModel::dismissNotice,
            searchZones = viewModel::searchZones,
            retry = viewModel::retry,
            signOut = viewModel::signOut,
            openNotificationSettings = { leads.openNotificationSettings() },
            openDevices = { leads.openDevices() },
            openPrivacyPolicy = { leads.openPrivacyPolicy() },
            openDeleteAccount = { leads.openDeleteAccount() }
        )
    }
    BackHandler(enabled = state.signingOut) {
        // Held here until the sign-out ends, which takes the app to Sign in.
    }
    SettingsScreen(state, actions, clock)
}
