package com.stridelikeaboss.feature.settings

import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Settings and its sign-out question in the seven languages, with the times, the zone and the day each writes. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2200dp-xhdpi")
class SettingsLocalesTest(
    private val language: String,
    private val written: List<String>,
    private val twelveHour: String,
    private val question: String
) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the quiet hours, the signed-in day and the Android rows read in the person's language`() {
        show()

        assertEquals(emptyList<String>(), written.filterNot(::shows))
    }

    @Test
    fun `a 12-hour clock writes the start as the language does`() {
        show(is24Hour = false)

        compose.onNodeWithTag(SettingsTags.STARTS).assertTextContains(twelveHour)
    }

    @Test
    fun `the sign-out question reads in the person's language`() {
        show(SettingsDialog.SIGN_OUT)

        compose.onNodeWithText(question).assertExists()
    }

    private fun shows(text: String): Boolean = compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty()

    private fun show(dialog: SettingsDialog? = null, is24Hour: Boolean = true) {
        RuntimeEnvironment.setQualifiers("+$language")
        val state = SettingsUiState(account = SAM, stored = DECISIONS_ONLY, fetchedAt = FETCHED, dialog = dialog)
        val clock = SettingsClock(is24Hour, TimeZone.getTimeZone("Europe/London"))
        compose.setContent { StrideTheme(darkTheme = false) { SettingsScreen(state, SettingsActions(), clock) } }
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun languages(): List<Array<Any>> = listOf(
            arrayOf(
                "en",
                listOf(
                    "22:00 to 07:00, United Kingdom Time",
                    "Signed in Nov 11, 2026 · your admin can sign it out",
                    "Sound and vibration for each event in Android settings",
                    "Language and light or dark follow your Android settings."
                ),
                "10:00 PM",
                "Sign out of this device?"
            ),
            arrayOf(
                "de",
                listOf(
                    "22:00 bis 07:00, Vereinigtes Königreich (Ortszeit)",
                    "Angemeldet am 11. Nov. 2026 · Ihr Admin kann es abmelden",
                    "Ton und Vibration für jedes Ereignis in den Android-Einstellungen",
                    "Sprache sowie heller oder dunkler Modus folgen Ihren Android-Einstellungen."
                ),
                "10:00\u202FPM",
                "Von diesem Gerät abmelden?"
            ),
            arrayOf(
                "es",
                listOf(
                    "De 22:00 a 7:00, hora de Reino Unido",
                    "Sesión iniciada el 11 nov 2026 · tu administrador puede cerrarla",
                    "Sonido y vibración de cada evento en los ajustes de Android",
                    "El idioma y el modo claro u oscuro siguen tus ajustes de Android."
                ),
                "10:00\u202Fp.\u00A0m.",
                "¿Cerrar sesión en este dispositivo?"
            ),
            arrayOf(
                "fr",
                listOf(
                    "De 22:00 à 07:00, heure : Royaume-Uni",
                    "Connecté le 11 nov. 2026 · votre administrateur peut le déconnecter",
                    "Son et vibration de chaque événement dans les paramètres Android",
                    "La langue et le mode clair ou sombre suivent vos paramètres Android."
                ),
                "10:00\u202FPM",
                "Se déconnecter de cet appareil ?"
            ),
            arrayOf(
                "ja",
                listOf(
                    "22:00〜7:00、イギリス時間",
                    "2026年11月11日 にサインイン · 管理者がサインアウトできます",
                    "Android の設定で各イベントの音とバイブレーションを変更",
                    "言語とライト／ダークは Android の設定に従います。"
                ),
                "午後10:00",
                "このデバイスからサインアウトしますか？"
            ),
            arrayOf(
                "pt",
                listOf(
                    "De 22:00 a 07:00, Horário Reino Unido",
                    "Conectado em 11 de nov. de 2026 · seu administrador pode desconectá-lo",
                    "Som e vibração de cada evento nas configurações do Android",
                    "O idioma e o modo claro ou escuro seguem as configurações do Android."
                ),
                "10:00\u202FPM",
                "Sair deste dispositivo?"
            ),
            arrayOf(
                "b+zh+Hans",
                listOf(
                    "22:00 至 07:00，英国时间",
                    "2026年11月11日 登录 · 你的管理员可以将其退出登录",
                    "在 Android 设置中管理每个事件的声音和振动",
                    "语言和浅色或深色模式跟随你的 Android 设置。"
                ),
                "下午10:00",
                "要在此设备上退出登录吗？"
            )
        )
    }
}
