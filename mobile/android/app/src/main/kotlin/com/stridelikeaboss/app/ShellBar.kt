package com.stridelikeaboss.app

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles

/** The AndroidDiff board's `.ttl`: the file's name in the mono title style, on one line ending in an ellipsis. */
@Composable
internal fun FileTitle(name: String) {
    Text(
        text = name,
        style = StrideTextStyles.fileTitle,
        // lesson-ok: the board draws the file's name on one line with an ellipsis; the full path wraps below it
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .padding(start = TITLE_AFTER_BACK)
            .semantics { heading() }
    )
}

/** The avatar's laid-out size: Material's icon button is 40 dp inside its 48 dp touch area. */
internal val MIN_TARGET = 48.dp
private val TITLE_AFTER_BACK = 4.dp
