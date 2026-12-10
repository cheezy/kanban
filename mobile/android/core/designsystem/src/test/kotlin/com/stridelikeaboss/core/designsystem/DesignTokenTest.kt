package com.stridelikeaboss.core.designsystem

import android.os.Build
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonColors
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Holds the generated theme to mobile/shared/tokens/tokens.json, the file
 * `mix mobile.tokens` writes it from, and to the contrast floors of
 * docs/dark-mode-contract.md.
 */
// Robolectric's legacy graphics give every text the same size, whatever its font.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DesignTokenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `every token has a colour in light and dark`() {
        assertEquals(tokenColors("light"), StrideColors.Light.byToken)
        assertEquals(tokenColors("dark"), StrideColors.Dark.byToken)
    }

    @Test
    fun `text colours reach 4_5 to 1 on their backgrounds`() {
        assertEquals(emptyList<String>(), textFloors.failuresIn(StrideColors.Light, "light"))
        assertEquals(emptyList<String>(), textFloors.failuresIn(StrideColors.Dark, "dark"))
    }

    @Test
    fun `incidental ink and brand colours reach 3 to 1`() {
        assertEquals(emptyList<String>(), graphicFloors.failuresIn(StrideColors.Light, "light"))
        assertEquals(emptyList<String>(), graphicFloors.failuresIn(StrideColors.Dark, "dark"))
    }

    @Test
    fun `form control borders reach 3 to 1 and dividers 1_5 to 1 on every surface`() {
        assertEquals(emptyList<String>(), borderFloors.failuresIn(StrideColors.Light, "light"))
        assertEquals(emptyList<String>(), borderFloors.failuresIn(StrideColors.Dark, "dark"))
    }

    @Test
    fun `every Material colour role is a Stride colour`() {
        assertEquals(emptySet<String>(), StrideLightColorScheme.roles().notIn(StrideColors.Light.byToken.values))
        assertEquals(emptySet<String>(), StrideDarkColorScheme.roles().notIn(StrideColors.Dark.byToken.values))
    }

    @Test
    fun `Material's text roles reach 4_5 to 1 on their containers and its outline 3 to 1`() {
        assertEquals(emptyList<String>(), StrideLightColorScheme.floors().failures("light"))
        assertEquals(emptyList<String>(), StrideDarkColorScheme.floors().failures("dark"))
    }

    @Test
    fun `the text styles are the text_style tokens`() {
        assertEquals(tokenTextStyles(), StrideTextStyles.byToken)
        assertEquals(tokenCapitals(), StrideTextStyles.capitals)
    }

    @Test
    fun `the radii are the radius tokens in dp`() {
        assertEquals(tokenRadii(), StrideRadius.byToken)
    }

    @Test
    fun `every Material type slot but the navigation label and the title is a text style`() {
        val unweighted = StrideTextStyles.byToken.values.map { it.copy(fontWeight = null) }

        assertEquals(
            emptySet<String>(),
            StrideTypography.slots()
                .filterKeys { it !in NAVIGATION_LABEL_SLOTS + TITLE_SLOTS }
                .mapValues { it.value.copy(fontWeight = null) }
                .notIn(unweighted)
        )
    }

    @Test
    fun `a button's text is body at the design's medium weight`() {
        assertEquals(StrideTextStyles.body.copy(fontWeight = FontWeight.Medium), StrideTypography.labelLarge)
    }

    @Test
    fun `a navigation bar's label is footnote at the design's 12 sp and medium weight`() {
        assertEquals(
            StrideTextStyles.footnote.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
            StrideTypography.labelMedium
        )
    }

    @Test
    fun `a title is title at the design's medium weight 1_45 line height and -0_01 em`() {
        assertEquals(
            StrideTextStyles.title.copy(
                fontWeight = FontWeight.Medium,
                lineHeight = 1.45.em,
                letterSpacing = (-0.01).em
            ),
            StrideTypography.titleLarge
        )
    }

    @Test
    fun `every other Material type slot keeps its text style's weight`() {
        val weighted = setOf("LabelLarge", "LabelLargeEmphasized") + TITLE_SLOTS + NAVIGATION_LABEL_SLOTS

        assertEquals(
            emptySet<String>(),
            StrideTypography.slots().filterKeys { it !in weighted }.notIn(StrideTextStyles.byToken.values)
        )
    }

    @Test
    fun `type sizes are in sp and line heights in em`() {
        assertEquals(emptySet<String>(), StrideTextStyles.byToken.filterValues { !it.fontSize.isSp }.keys)
        assertEquals(emptySet<String>(), StrideTextStyles.byToken.filterValues { !it.lineHeight.isEm }.keys)
    }

    @Test
    fun `type styles scale with font scale up to 200%`() {
        val standard = mutableMapOf<String, Int>()
        val largest = mutableMapOf<String, Int>()
        compose.setContent {
            StrideTheme {
                // Scrolling gives every line the height it asks for, however small the window.
                Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                    TextStyleHeights(fontScale = 1f, heights = standard)
                    TextStyleHeights(fontScale = 2f, heights = largest)
                }
            }
        }
        compose.waitForIdle()

        assertEquals(StrideTextStyles.byToken.keys, standard.keys)
        assertEquals(emptySet<String>(), standard.filterValues { it <= 0 }.keys)
        // Android scales small text the most and large text less, so a line is
        // higher at 200%, but only the small styles are twice as high.
        assertEquals(
            "at 100% $standard, at 200% $largest",
            emptySet<String>(),
            standard.filter { (style, height) -> largest.getValue(style) <= height }.keys
        )
        assertTrue(
            "at 100% $standard, at 200% $largest",
            largest.getValue("footnote") >= standard.getValue("footnote") * SMALL_TEXT_GROWTH
        )
    }

    @Test
    fun `a line of text is no shorter than its line height`() {
        val heights = mutableMapOf<String, Int>()
        compose.setContent {
            Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                TextStyleHeights(fontScale = 1f, heights = heights)
            }
        }
        compose.waitForIdle()

        // Compose trims the first and the last line by default, which makes a
        // one-line text shorter than its line height. One line is never drawn
        // shorter than its font, so the two titles, whose line heights are the
        // tightest, come out higher than theirs.
        val expected = tokenLineHeights()
        assertEquals(expected.keys, heights.keys)
        assertEquals(
            "one line is $heights, the tokens say $expected",
            emptySet<String>(),
            heights.filter { (style, height) -> height < expected.getValue(style) - 1 }.keys
        )
    }

    @Test
    fun `the main button is ink with surface text in the light theme`() {
        val colors = mainButtonColors(darkTheme = false)

        assertEquals(StrideColors.Light.ink, colors.containerColor)
        assertEquals(StrideColors.Light.surface, colors.contentColor)
    }

    @Test
    fun `the main button is ink with surface text in the dark theme`() {
        val colors = mainButtonColors(darkTheme = true)

        assertEquals(StrideColors.Dark.ink, colors.containerColor)
        assertEquals(StrideColors.Dark.surface, colors.contentColor)
    }

    @Test
    fun `a disabled main button is the sunken surface with ink 3 text in the light theme`() {
        val colors = mainButtonColors(darkTheme = false)

        assertEquals(StrideColors.Light.surfaceSunken, colors.disabledContainerColor)
        assertEquals(StrideColors.Light.ink3, colors.disabledContentColor)
    }

    @Test
    fun `a disabled main button is the sunken surface with ink 3 text in the dark theme`() {
        val colors = mainButtonColors(darkTheme = true)

        assertEquals(StrideColors.Dark.surfaceSunken, colors.disabledContainerColor)
        assertEquals(StrideColors.Dark.ink3, colors.disabledContentColor)
    }

    @Test
    fun `the light theme is Stride's colours and type on a device that offers wallpaper colours`() {
        val theme = shownTheme(darkTheme = false)

        assertTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
        assertSame(StrideLightColorScheme, theme.scheme)
        assertSame(StrideColors.Light, theme.colors)
        assertSame(StrideTypography, theme.typography)
    }

    @Test
    fun `the dark theme is Stride's colours and type on a device that offers wallpaper colours`() {
        val theme = shownTheme(darkTheme = true)

        assertTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
        assertSame(StrideDarkColorScheme, theme.scheme)
        assertSame(StrideColors.Dark, theme.colors)
        assertSame(StrideTypography, theme.typography)
    }

    @Test
    fun `the theme is light while the system is`() {
        assertSame(StrideColors.Light, shownTheme(darkTheme = null).colors)
    }

    @Test
    @Config(qualifiers = "night")
    fun `the theme is dark while the system is`() {
        val theme = shownTheme(darkTheme = null)

        assertSame(StrideDarkColorScheme, theme.scheme)
        assertSame(StrideColors.Dark, theme.colors)
    }

    @Test
    fun `a colour read outside the theme is the light theme's`() {
        lateinit var colors: StrideColors
        compose.setContent { colors = StrideTheme.colors }
        compose.waitForIdle()

        assertSame(StrideColors.Light, colors)
    }

    private fun mainButtonColors(darkTheme: Boolean): ButtonColors {
        lateinit var colors: ButtonColors
        compose.setContent { StrideTheme(darkTheme) { colors = StrideButtonDefaults.mainColors() } }
        compose.waitForIdle()
        return colors
    }

    /** What [StrideTheme] gives its content; `null` leaves the theme to the system. */
    private fun shownTheme(darkTheme: Boolean?): ShownTheme {
        lateinit var shown: ShownTheme
        compose.setContent {
            val content = @Composable {
                shown = ShownTheme(MaterialTheme.colorScheme, StrideTheme.colors, MaterialTheme.typography)
            }
            if (darkTheme == null) StrideTheme(content = content) else StrideTheme(darkTheme, content)
        }
        compose.waitForIdle()
        return shown
    }
}

private class ShownTheme(val scheme: ColorScheme, val colors: StrideColors, val typography: Typography)

/** Draws one line in every text style at a font scale and notes how high each is, in pixels. */
@Composable
private fun TextStyleHeights(fontScale: Float, heights: MutableMap<String, Int>) {
    CompositionLocalProvider(LocalDensity provides Density(density = 1f, fontScale = fontScale)) {
        Column {
            for ((token, style) in StrideTextStyles.byToken) {
                Text(text = "Stride", style = style, onTextLayout = { heights[token] = it.size.height })
            }
        }
    }
}

// The smallest sans style, 13 sp, is 25 dp at 200% in Android's font scale table.
private const val SMALL_TEXT_GROWTH = 1.5

private val themes: JSONObject by lazy {
    val file = System.getProperty("stride.tokensFile") ?: error("stride.tokensFile is not set")
    JSONObject(File(file).readText()).getJSONObject("themes")
}

private fun tokenColors(theme: String): Map<String, Color> {
    val colors = themes.getJSONObject(theme).getJSONObject("color")
    return colors.keys().asSequence().associateWith { composeColor(colors.getJSONObject(it).getString("hex")) }
}

/** A CSS hex, `#rrggbb` or `#rrggbbaa`, as Compose reads a colour: alpha first. */
private fun composeColor(hex: String): Color {
    val digits = hex.removePrefix("#")
    val alpha = if (digits.length == CSS_HEX_WITH_ALPHA) digits.drop(CSS_HEX).toLong(HEX) else OPAQUE
    return Color((alpha shl ALPHA_SHIFT) or digits.take(CSS_HEX).toLong(HEX))
}

private const val CSS_HEX = 6
private const val CSS_HEX_WITH_ALPHA = 8
private const val HEX = 16
private const val OPAQUE = 0xFFL
private const val ALPHA_SHIFT = 24

private val tokenFamilies = mapOf("font-sans" to StrideFonts.Geist, "font-mono" to StrideFonts.GeistMono)

private fun tokenTextStyles(): Map<String, TextStyle> {
    val styles = themes.getJSONObject("light").getJSONObject("text_style")
    return styles.keys().asSequence().associateWith { name ->
        val style = styles.getJSONObject(name)
        TextStyle(
            fontFamily = tokenFamilies.getValue(style.getString("family")),
            fontWeight = FontWeight(style.getInt("weight")),
            fontSize = style.getDouble("size_pt").sp,
            lineHeight = style.getDouble("line_height").em,
            letterSpacing = style.getDouble("letter_spacing_em").em,
            lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None)
        )
    }
}

/** How high one line of each text style is at the standard font scale, in pixels at a density of 1. */
private fun tokenLineHeights(): Map<String, Double> {
    val styles = themes.getJSONObject("light").getJSONObject("text_style")
    return styles.keys().asSequence().associateWith {
        styles.getJSONObject(it).getDouble("size_pt") * styles.getJSONObject(it).getDouble("line_height")
    }
}

private fun tokenCapitals(): Set<TextStyle> {
    val styles = themes.getJSONObject("light").getJSONObject("text_style")
    return tokenTextStyles().filterKeys { styles.getJSONObject(it).getBoolean("uppercase") }.values.toSet()
}

private fun tokenRadii(): Map<String, Dp> {
    val radii = themes.getJSONObject("light").getJSONObject("radius")
    return radii.keys().asSequence().associateWith { radii.getDouble(it).dp }
}

/** A colour that must reach [ratio] to 1 against the colour it is drawn on. */
private class Floor(val ink: String, val on: String, val ratio: Double)

private const val TEXT = 4.5
private const val GRAPHIC = 3.0
private const val BORDER = 1.5

private val surfaces = listOf("bg", "surface", "surface-2", "surface-sunken")
private val statuses = listOf("backlog", "ready", "doing", "review", "done", "blocked")
private val labels = listOf("red", "orange", "yellow", "green", "teal", "blue", "purple", "pink", "gray")
private val brands = listOf("orange", "violet")

// The pairs `mix dark_mode.contrast` holds the web to and the iOS app's
// DesignTokenTests hold it to.
private val textFloors: List<Floor> =
    surfaces.flatMap { surface -> listOf("ink", "ink-2", "ink-3").map { Floor(it, surface, TEXT) } } +
        statuses.map { Floor("st-$it", "st-$it-soft", TEXT) } +
        labels.map { Floor("label-$it", "label-$it-soft", TEXT) } +
        brands.map { Floor("stride-$it-ink", "stride-$it-soft", TEXT) } +
        listOf("white", "lead", "caption", "cyan", "yellow").map { Floor("hitme-$it", "hitme-navy", TEXT) } +
        listOf(Floor("hitme-on-cyan", "hitme-cyan", TEXT), Floor("hitme-navy", "hitme-white", TEXT))

// --ink-4 is for incidental text only, which the contract holds to 3:1.
private val graphicFloors: List<Floor> =
    surfaces.map { Floor("ink-4", it, GRAPHIC) } + brands.map { Floor("stride-$it", "bg", GRAPHIC) }

// A divider reaches 1.5:1; a form control's border is its only edge, so it reaches 3:1.
private val borderFloors: List<Floor> =
    surfaces.flatMap { surface -> listOf("line", "line-2", "line-strong").map { Floor(it, surface, BORDER) } } +
        surfaces.map { Floor("line-input", it, GRAPHIC) } +
        statuses.map { Floor("line", "st-$it-soft", BORDER) } +
        labels.map { Floor("line", "label-$it-soft", BORDER) }

private fun List<Floor>.failuresIn(colors: StrideColors, theme: String): List<String> {
    val byToken = colors.byToken
    return map { Measured("--${it.ink} on --${it.on}", byToken.getValue(it.ink), byToken.getValue(it.on), it.ratio) }
        .failures(theme)
}

/** A pair of colours with the ratio it must reach. */
private class Measured(val name: String, val ink: Color, val on: Color, val floor: Double)

private fun List<Measured>.failures(theme: String): List<String> = filter { contrast(it.ink, it.on) < it.floor }
    .map { "${it.name} is ${contrast(it.ink, it.on)}:1 in $theme, under ${it.floor}:1" }

/** The WCAG contrast ratio of two opaque colours. */
private fun contrast(first: Color, second: Color): Double {
    val lighter = maxOf(first.luminance(), second.luminance())
    val darker = minOf(first.luminance(), second.luminance())
    return (lighter + LUMINANCE_OFFSET) / (darker + LUMINANCE_OFFSET)
}

private const val LUMINANCE_OFFSET = 0.05

/** Every pair of Material roles a component draws as text, or as a control's border, on a container. */
private fun ColorScheme.floors(): List<Measured> {
    val containers = mapOf(
        "background" to background,
        "surface" to surface,
        "surfaceVariant" to surfaceVariant,
        "surfaceBright" to surfaceBright,
        "surfaceDim" to surfaceDim,
        "surfaceContainerLowest" to surfaceContainerLowest,
        "surfaceContainerLow" to surfaceContainerLow,
        "surfaceContainer" to surfaceContainer,
        "surfaceContainerHigh" to surfaceContainerHigh,
        "surfaceContainerHighest" to surfaceContainerHighest
    )
    val onContainers = mapOf(
        "onBackground" to onBackground,
        "onSurface" to onSurface,
        "onSurfaceVariant" to onSurfaceVariant,
        "primary" to primary,
        "secondary" to secondary,
        "tertiary" to tertiary,
        "error" to error
    )
    val pairs = listOf(
        Measured("onPrimary on primary", onPrimary, primary, TEXT),
        Measured("onPrimaryContainer on primaryContainer", onPrimaryContainer, primaryContainer, TEXT),
        Measured("onPrimaryFixed on primaryFixed", onPrimaryFixed, primaryFixed, TEXT),
        Measured("onPrimaryFixedVariant on primaryFixedDim", onPrimaryFixedVariant, primaryFixedDim, TEXT),
        Measured("onSecondary on secondary", onSecondary, secondary, TEXT),
        Measured("onSecondaryContainer on secondaryContainer", onSecondaryContainer, secondaryContainer, TEXT),
        Measured("onSecondaryFixed on secondaryFixed", onSecondaryFixed, secondaryFixed, TEXT),
        Measured("onSecondaryFixedVariant on secondaryFixedDim", onSecondaryFixedVariant, secondaryFixedDim, TEXT),
        Measured("onTertiary on tertiary", onTertiary, tertiary, TEXT),
        Measured("onTertiaryContainer on tertiaryContainer", onTertiaryContainer, tertiaryContainer, TEXT),
        Measured("onTertiaryFixed on tertiaryFixed", onTertiaryFixed, tertiaryFixed, TEXT),
        Measured("onTertiaryFixedVariant on tertiaryFixedDim", onTertiaryFixedVariant, tertiaryFixedDim, TEXT),
        Measured("onError on error", onError, error, TEXT),
        Measured("onErrorContainer on errorContainer", onErrorContainer, errorContainer, TEXT),
        Measured("inverseOnSurface on inverseSurface", inverseOnSurface, inverseSurface, TEXT),
        Measured("inversePrimary on inverseSurface", inversePrimary, inverseSurface, TEXT)
    )
    return pairs + containers.flatMap { (container, colour) ->
        onContainers.map { (role, ink) -> Measured("$role on $container", ink, colour, TEXT) } +
            Measured("outline on $container", outline, colour, GRAPHIC) +
            Measured("outlineVariant on $container", outlineVariant, colour, BORDER)
    }
}

/** Every colour role of the scheme by name, the ones a later Material release adds included. */
private fun ColorScheme.roles(): Map<String, Color> = ColorScheme::class.java.methods
    .filter {
        it.name.startsWith("get") && it.parameterCount == 0 && it.returnType == Long::class.javaPrimitiveType
    }
    .associate { it.name.removePrefix("get").substringBefore('-') to Color((it.invoke(this) as Long).toULong()) }

/** The navigation label's slots, drawn at the design's 12 sp, where footnote is 13. */
private val NAVIGATION_LABEL_SLOTS = setOf("LabelMedium", "LabelMediumEmphasized")

/** The title's slots, drawn at the line height and letter spacing the design gives a title. */
private val TITLE_SLOTS = setOf("TitleLarge", "TitleLargeEmphasized")

/** Every slot of the type scale by name, Material's emphasized ones included. */
private fun Typography.slots(): Map<String, TextStyle> = Typography::class.java.methods
    .filter { it.name.startsWith("get") && it.parameterCount == 0 && it.returnType == TextStyle::class.java }
    .associate { it.name.removePrefix("get") to it.invoke(this) as TextStyle }

/** The names whose value is not one of [allowed]. */
private fun <T> Map<String, T>.notIn(allowed: Collection<T>): Set<String> = filterValues { it !in allowed }.keys
