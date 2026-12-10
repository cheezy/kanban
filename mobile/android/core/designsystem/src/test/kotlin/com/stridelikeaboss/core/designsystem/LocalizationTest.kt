package com.stridelikeaboss.core.designsystem

import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.util.Locale
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Holds the generated strings.xml files to mobile/shared/strings, which
 * `mix mobile.strings` writes from the same strings of the mobile gettext
 * domain: what Android reads back in each locale is the shared text with its
 * arguments filled in by their order in English, without the strings only the
 * iOS app shows.
 */
@RunWith(AndroidJUnit4::class)
class LocalizationTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val strings = R.string::class.java.ids()
    private val plurals = R.plurals::class.java.ids()
    private val localized = mutableMapOf<String, Resources>()

    @Test
    fun `every key exists in all seven locales`() {
        assertEquals(LANGUAGE_TAGS.keys, shared.keys)
        assertEquals(english.strings.keys - IOS_ONLY, strings.keys)
        assertEquals(english.plurals.keys, plurals.keys)
        assertEquals(emptyList<String>(), LANGUAGE_TAGS.keys.flatMap { stringFailures(it) })
    }

    @Test
    fun `plurals render for 0, 1 and many`() {
        val failures = LANGUAGE_TAGS.keys.flatMap { locale -> QUANTITIES.flatMap { pluralFailures(locale, it) } }

        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `French and Portuguese show zero in the one form`() {
        val told = ZERO_IS_ONE.flatMap { locale ->
            shared.getValue(locale).plurals.filterValues { it["one"] != it["other"] }.keys.map { locale to it }
        }
        val failures = told.filter { (locale, key) ->
            val one = shared.getValue(locale).plurals.getValue(key).getValue("one")
            readPlural(locale, key, 0) != one.filled(pluralArguments(key, 0))
        }

        assertTrue("some plural's one form differs from its other form", told.isNotEmpty())
        assertEquals(emptyList<Pair<String, String>>(), failures)
    }

    @Test
    fun `the French and Portuguese one forms keep their count`() {
        val failures = ZERO_IS_ONE.flatMap { locale ->
            listOf(0, 1).flatMap { count ->
                plurals.keys.filter {
                    count.toString() !in readPlural(locale, it, count)
                }.map { "$locale $it at $count" }
            }
        }

        assertEquals(emptyList<String>(), failures)
    }

    // The percent sign is what gettext writes before a placeholder. Kotlin warns
    // that it can trouble a Windows path, and a test's name is in none.
    @Suppress("DANGEROUS_CHARACTERS")
    @Test
    fun `%{name} placeholders become positional %1$s specifiers`() {
        val failures = LANGUAGE_TAGS.keys.flatMap { locale ->
            val singular = strings.keys.mapNotNull { specifierFailure(locale, it, rawString(locale, it), whole = true) }
            val plural = plurals.keys.flatMap { key ->
                QUANTITIES.mapNotNull { specifierFailure(locale, key, rawPlural(locale, key, it), whole = false) }
            }
            singular + plural
        }

        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `{name} placeholders become positional specifiers in English order`() {
        val reordered = LANGUAGE_TAGS.keys.flatMap { locale ->
            strings.keys.filter { sharedText(locale, it).placeholders() != sharedText("en", it).placeholders() }
        }
        val failures = LANGUAGE_TAGS.keys.flatMap { locale ->
            strings.keys.mapNotNull { key ->
                val names = sharedText("en", key).placeholders()
                val expected = sharedText(locale, key).everyPlaceholder().map { names.indexOf(it) + 1 }
                val found = SPECIFIER.findAll(rawString(locale, key)).map { it.groupValues[1].toInt() }.toList()
                "$locale $key numbers its arguments $found".takeIf { found != expected }
            }
        }

        assertTrue("some translation puts its arguments in another order", reordered.isNotEmpty())
        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `the iOS-only keys are not generated`() {
        assertEquals("each is a string the iOS app has", IOS_ONLY, IOS_ONLY intersect english.strings.keys)
        assertEquals(emptySet<String>(), IOS_ONLY intersect strings.keys)
    }

    @Test
    fun `an apostrophe reads back as written`() {
        val keys = strings.keys.filter { "'" in sharedText("en", it) }
        val failures = keys.filter { key -> readString("en", key).let { "'" !in it || "\\" in it } }

        assertTrue("some English string has an apostrophe", keys.isNotEmpty())
        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `French keeps its curly apostrophes`() {
        val keys = strings.keys.filter { CURLY_APOSTROPHE in sharedText("fr", it) }
        val failures = strings.keys.filter { key ->
            readString("fr", key).let { read -> "'" in read || (key in keys && CURLY_APOSTROPHE !in read) }
        }

        assertTrue("some French string has an apostrophe", keys.isNotEmpty())
        assertEquals(emptyList<String>(), failures)
    }

    @Test
    fun `bold Markdown spans are kept`() {
        val keys = strings.keys.filter { BOLD in sharedText("en", it) }
        val failures = LANGUAGE_TAGS.keys.flatMap { locale ->
            keys.filter { BOLD_SPAN.findAll(readString(locale, it)).count() != 1 }.map { "$locale $it" }
        }

        assertTrue(keys.containsAll(listOf("sign_in_point_ready", "sign_in_point_unblock")))
        assertEquals(emptyList<String>(), failures)
    }

    private fun stringFailures(locale: String): List<String> = strings.keys.mapNotNull { key ->
        val text = shared.getValue(locale).strings[key]
        val read = readString(locale, key)
        when {
            text == null -> "$locale $key is not in the shared file"
            read.isBlank() -> "$locale $key is empty"
            read != text.filled(arguments(key)) -> "$locale $key reads \"$read\""
            else -> null
        }
    }

    private fun pluralFailures(locale: String, quantity: Int): List<String> = plurals.keys.mapNotNull { key ->
        val category = category(locale, quantity)
        val form = shared.getValue(locale).plurals[key]?.get(category)
        val read = readPlural(locale, key, quantity)
        when {
            form == null -> "$locale $key has no $category form in the shared file"
            read != form.filled(pluralArguments(key, quantity)) -> "$locale $key at $quantity reads \"$read\""
            else -> null
        }
    }

    /**
     * What is wrong with a resource's format specifiers, or null: none but
     * English's arguments, each numbered by its place there, and every one of
     * them when the text is [whole] (a plural's one form may leave its count out).
     * A text English gives no arguments may hold a percent sign of its own,
     * which the generator writes as it is in an unformatted string.
     */
    private fun specifierFailure(locale: String, key: String, raw: String, whole: Boolean): String? {
        val source = english.strings[key] ?: english.plurals.getValue(key).getValue("other")
        val expected = source.placeholders().mapIndexed { index, name -> "%${index + 1}\$${specifierType(name)}" }
        val found = SPECIFIER.findAll(raw).map { it.value }.toList()
        val stray = raw.replace("%%", "").count { it == '%' } - found.size
        return when {
            PLACEHOLDER.containsMatchIn(raw) -> "$locale $key keeps a {name}: $raw"
            expected.isEmpty() && !NUMBERED.containsMatchIn(raw) -> null
            stray != 0 || !expected.containsAll(found) -> "$locale $key has a specifier English lacks: $raw"
            whole && found.toSet() != expected.toSet() -> "$locale $key lost an argument: $raw"
            else -> null
        }
    }

    private fun sharedText(locale: String, key: String): String = shared.getValue(locale).strings.getValue(key)

    private fun arguments(key: String): List<Pair<String, Any>> =
        sharedText("en", key).placeholders().map { it to argument(it, COUNT) }

    private fun pluralArguments(key: String, quantity: Int): List<Pair<String, Any>> =
        english.plurals.getValue(key).getValue("other").placeholders().map { it to argument(it, quantity) }

    private fun readString(locale: String, key: String): String {
        val values = arguments(key).map { it.second }.toTypedArray()
        val id = strings.getValue(key)
        return if (values.isEmpty()) resources(locale).getString(id) else resources(locale).getString(id, *values)
    }

    private fun readPlural(locale: String, key: String, quantity: Int): String {
        val values = pluralArguments(key, quantity).map { it.second }.toTypedArray()
        return resources(locale).getQuantityString(plurals.getValue(key), quantity, *values)
    }

    private fun rawString(locale: String, key: String): String =
        resources(locale).getText(strings.getValue(key)).toString()

    private fun rawPlural(locale: String, key: String, quantity: Int): String =
        resources(locale).getQuantityText(plurals.getValue(key), quantity).toString()

    private fun resources(locale: String): Resources = localized.getOrPut(locale) {
        val configuration = Configuration(context.resources.configuration)
        configuration.setLocale(Locale.forLanguageTag(LANGUAGE_TAGS.getValue(locale)))
        context.createConfigurationContext(configuration).resources
    }

    private companion object {
        // A shared locale and the tag Android knows it by.
        val LANGUAGE_TAGS = listOf("de", "en", "es", "fr", "ja", "pt").associateWith { it } + ("zh" to "zh-Hans")

        val IOS_ONLY = setOf(
            "info_plist_face_id_usage",
            "review_approve_biometric",
            "settings_follows_ios",
            "settings_system_sounds",
            "sign_in_passcode_required",
            "sign_in_point_review_face_id",
            "sign_in_point_review_passcode",
            "sign_in_point_review_touch_id",
            "update_required_action"
        )

        // CLDR has a many form for es, fr and pt at a million; no file has one, so Android shows other.
        val QUANTITIES = listOf(0, 1, 5, 1_000_000)
        val ONE_FORM = setOf("ja", "zh")
        val ZERO_IS_ONE = setOf("fr", "pt")
        val INTEGERS = setOf("count", "done")
        const val COUNT = 3
        const val DONE = 7
        const val CURLY_APOSTROPHE = "’"
        const val BOLD = "**"
        val BOLD_SPAN = Regex("""\*\*[^*]+\*\*""")
        val PLACEHOLDER = Regex("""\{(\w+)\}""")
        val SPECIFIER = Regex("""%(\d+)\$[sd]""")
        val NUMBERED = Regex("""%\d+\$""")

        val shared: Map<String, SharedStrings> by lazy {
            val dir = System.getProperty("stride.stringsDir") ?: error("stride.stringsDir is not set")
            File(dir).listFiles { file -> file.extension == "json" }.orEmpty()
                .associate { it.nameWithoutExtension to SharedStrings(JSONObject(it.readText())) }
        }

        val english: SharedStrings by lazy { shared.getValue("en") }

        fun Class<*>.ids(): Map<String, Int> = fields.associate { it.name to it.getInt(null) }

        // The category CLDR gives a count in each locale, as mobile/shared/strings/README.md says.
        fun category(locale: String, quantity: Int): String = when {
            locale in ONE_FORM -> "other"
            quantity == 1 -> "one"
            quantity == 0 && locale in ZERO_IS_ONE -> "one"
            else -> "other"
        }

        fun argument(name: String, count: Int): Any = when (name) {
            "count" -> count
            "done" -> DONE
            else -> "[$name]"
        }

        fun specifierType(name: String): String = if (name in INTEGERS) "d" else "s"

        fun String.everyPlaceholder(): List<String> = PLACEHOLDER.findAll(this).map { it.groupValues[1] }.toList()

        fun String.placeholders(): List<String> = everyPlaceholder().distinct()

        fun String.filled(arguments: List<Pair<String, Any>>): String =
            arguments.fold(this) { text, (name, value) -> text.replace("{$name}", value.toString()) }
    }
}

/** One locale's file in mobile/shared/strings: its strings, and each plural's forms by CLDR category. */
private class SharedStrings(json: JSONObject) {
    val strings: Map<String, String> = json.getJSONObject("strings").let { texts ->
        texts.keys().asSequence().associateWith { texts.getString(it) }
    }

    val plurals: Map<String, Map<String, String>> = json.getJSONObject("plurals").let { forms ->
        forms.keys().asSequence().associateWith { key ->
            forms.getJSONObject(key).let { form -> form.keys().asSequence().associateWith { form.getString(it) } }
        }
    }
}
