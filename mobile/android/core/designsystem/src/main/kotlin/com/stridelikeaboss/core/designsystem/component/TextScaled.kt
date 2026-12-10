package com.stridelikeaboss.core.designsystem.component

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import java.util.Locale

/**
 * A size that grows with the font scale, for a dot, an icon or an avatar that
 * sits beside text: it grows as text of the same size in sp does, which
 * Android scales less above 100% the larger the text, so it keeps pace with
 * the text inside or beside it.
 */
@Composable
@ReadOnlyComposable
internal fun textScaled(value: Float): Dp = with(LocalDensity.current) { value.sp.toDp() }

/** The locale the composition shows, which a test sets through its qualifiers. */
@Composable
@ReadOnlyComposable
internal fun currentLocale(): Locale = LocalConfiguration.current.locales[0]

/** Long words break with a hyphen, as the iOS app's text does, rather than mid-word. */
internal fun TextStyle.wrapping(): TextStyle = copy(hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph)
