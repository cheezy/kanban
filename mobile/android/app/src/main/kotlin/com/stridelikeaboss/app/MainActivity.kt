package com.stridelikeaboss.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.stridelikeaboss.core.designsystem.StrideTheme
import dagger.hilt.android.AndroidEntryPoint

/** The app's single activity. Until the first screens arrive it shows the placeholder. */
@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            StrideTheme {
                PlaceholderScreen()
            }
        }
    }
}
