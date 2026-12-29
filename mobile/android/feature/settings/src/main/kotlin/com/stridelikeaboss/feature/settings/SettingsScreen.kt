package com.stridelikeaboss.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.SettingsChange
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideBackButton
import com.stridelikeaboss.core.designsystem.component.StrideBarTitle
import com.stridelikeaboss.core.designsystem.component.strideBarColors
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.Locale

/** What Settings sends back. */
@Immutable
internal class SettingsActions(
    val back: () -> Unit = {},
    val change: (SettingsChange) -> Unit = {},
    val open: (SettingsDialog) -> Unit = {},
    val closeDialog: () -> Unit = {},
    val closeNotice: () -> Unit = {},
    val searchZones: (String, Locale) -> Unit = { _, _ -> },
    val retry: () -> Unit = {},
    val signOut: () -> Unit = {},
    val openNotificationSettings: () -> Unit = {},
    val openDevices: () -> Unit = {},
    val openPrivacyPolicy: () -> Unit = {},
    val openDeleteAccount: () -> Unit = {}
)

/**
 * Settings, as the design's AndroidSettings draws it: a pushed screen on the
 * sunken surface with a back arrow to Now, and under it the account's links,
 * which the board does not draw. All but the notification settings, which
 * show only when there are any, shows in every state.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsScreen(state: SettingsUiState, actions: SettingsActions, clock: SettingsClock) {
    val sunken = StrideTheme.colors.surfaceSunken
    Scaffold(
        topBar = {
            TopAppBar(
                title = { StrideBarTitle(stringResource(DesignR.string.shell_settings), afterBack = true) },
                navigationIcon = {
                    StrideBackButton(
                        stringResource(DesignR.string.shell_back_to_now),
                        onClick = actions.back,
                        enabled = state.canLeave
                    )
                },
                colors = strideBarColors(sunken)
            )
        },
        containerColor = sunken
    ) { padding ->
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(padding)
                .testTag(SettingsTags.LIST)
        ) {
            Column(
                Modifier.widthIn(max = SettingsLayout.MaxWidth).fillMaxWidth().padding(top = 4.dp, bottom = 16.dp)
            ) {
                state.account?.let { account -> AccountRow(account) }
                SettingsBody(state, actions, clock)
                DeviceGroup(state, actions, clock)
                AccountGroup(actions)
                Text(
                    text = stringResource(DesignR.string.settings_follows_android),
                    color = StrideTheme.colors.ink3,
                    style = StrideTextStyles.footnote.wrapping(),
                    modifier = Modifier.padding(start = 20.dp, top = 6.dp, end = 20.dp)
                )
            }
        }
    }
    SettingsDialogs(state, actions, clock)
}

@Composable
private fun SettingsBody(state: SettingsUiState, actions: SettingsActions, clock: SettingsClock) {
    when (state.content) {
        SettingsContent.LOADING -> Loading(stringResource(DesignR.string.settings_loading))

        SettingsContent.FAILED -> {
            BodyText(stringResource(DesignR.string.settings_load_failed))
            RetryButton(actions.retry)
        }

        SettingsContent.NOTHING_SAVED -> OfflineNotice(
            stringResource(DesignR.string.settings_offline_nothing),
            Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
        )

        SettingsContent.PLAN_REQUIRED -> BodyText(stringResource(DesignR.string.settings_plan_required))

        SettingsContent.SETTINGS -> {
            state.offlineSince?.let { fetchedAt ->
                OfflineBanner(
                    fetchedAt = fetchedAt,
                    timeZone = clock.zone,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
                Text(
                    text = stringResource(DesignR.string.settings_needs_connection),
                    color = StrideTheme.colors.ink2,
                    style = StrideTextStyles.footnote.wrapping(),
                    modifier = Modifier.padding(horizontal = 16.dp)
                )
                if (state.canRetry) RetryButton(actions.retry)
            }
            NotificationGroups(state, actions, clock)
        }
    }
}

@Composable
private fun BodyText(text: String) {
    Text(
        text = text,
        color = StrideTheme.colors.ink2,
        style = MaterialTheme.typography.bodyLarge.wrapping(),
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp)
    )
}

@Composable
private fun RetryButton(onRetry: () -> Unit) {
    SheetTextButton(
        text = stringResource(DesignR.string.settings_retry),
        onClick = onRetry,
        // Its label lines up with the text above it, 16 dp in, past the button's own 20 dp.
        modifier = Modifier.offset(x = (-4).dp).testTag(SettingsTags.RETRY)
    )
}

/** Boxes where the groups will be, read as one [label]. */
@Composable
private fun Loading(label: String) {
    Column(
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp)
            .clearAndSetSemantics {
                contentDescription = label
                testTag = SettingsTags.LOADING
            }
    ) {
        LOADING_HEIGHTS.forEach { height ->
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(height)
                    .background(StrideTheme.colors.surface, MaterialTheme.shapes.large)
            )
        }
    }
}

private val LOADING_HEIGHTS = listOf(112.dp, 224.dp, 224.dp)
