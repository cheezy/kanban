package com.stridelikeaboss.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * Settings as the AndroidSettings artboard opens it, pushed over the whole
 * shell on the sunken surface with a back arrow to Now; a placeholder until
 * its task fills it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsPlaceholder(onBack: () -> Unit) {
    val sunken = StrideTheme.colors.surfaceSunken
    Scaffold(
        topBar = {
            TopAppBar(
                title = { BarTitle(stringResource(DesignR.string.shell_settings), afterBack = true) },
                navigationIcon = { BackButton(stringResource(DesignR.string.shell_back_to_now), onClick = onBack) },
                colors = barColors(sunken)
            )
        },
        containerColor = sunken
    ) { padding -> Box(Modifier.padding(padding).fillMaxSize()) }
}
