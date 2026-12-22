package com.stridelikeaboss.feature.agents

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The explainer's sentences and the not-found copy, as the screen shows them in the seven languages. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class TargetLocalesTest(
    private val language: String,
    private val heading: String,
    private val slip: String,
    private val notFound: String
) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the explainer reads in the person's language, its dates too`() {
        show(TargetDetails.state(TargetDetails.atRisk))

        compose.onNodeWithText(heading).assertIsDisplayed()
        compose.onNodeWithText(slip).assertIsDisplayed()
    }

    @Test
    fun `not found reads in the person's language`() {
        show(TargetUiState(targetId = 31, gone = true))

        compose.onNodeWithText(notFound).assertIsDisplayed()
    }

    private fun show(state: TargetUiState) {
        RuntimeEnvironment.setQualifiers("+$language")
        compose.setContent {
            StrideTheme(darkTheme = false) {
                TargetScreen(state, TargetActions(), timeZone = TimeZone.getTimeZone("UTC"))
            }
        }
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun languages(): List<Array<Any>> = listOf(
            arrayOf(
                "en",
                "Why it's at risk",
                "Finishing at the current pace would land Dec 22, 2026, after the Dec 15, 2026 target. " +
                    "Reduce remaining work or move the target date.",
                "This target can't be opened. It is gone, or you can no longer see it."
            ),
            arrayOf(
                "de",
                "Warum sie gefährdet ist",
                "Beim aktuellen Tempo wäre der Abschluss am 22.12.2026 und damit nach dem Zieldatum 15.12.2026. " +
                    "Reduzieren Sie die verbleibende Arbeit oder verschieben Sie das Zieldatum.",
                "Diese Zielvorgabe lässt sich nicht öffnen. " +
                    "Es gibt sie nicht mehr, oder Sie können sie nicht mehr sehen."
            ),
            arrayOf(
                "es",
                "Por qué está en riesgo",
                "Al ritmo actual, la finalización sería el 22 dic 2026, " +
                    "posterior a la fecha objetivo del 15 dic 2026. Reduce el trabajo restante o cambia la fecha objetivo.",
                "No se puede abrir esta meta. Ya no existe o ya no puedes verla."
            ),
            arrayOf(
                "fr",
                "Pourquoi elle est à risque",
                "Au rythme actuel, l’achèvement tomberait le 22 déc. 2026, après la date cible du 15 déc. 2026. " +
                    "Réduisez le travail restant ou déplacez la date cible.",
                "Impossible d’ouvrir cette cible. Elle n’existe plus, ou vous ne pouvez plus la voir."
            ),
            arrayOf(
                "ja",
                "リスクがある理由",
                "現在のペースでは完了は 2026/12/22 となり、目標日 2026/12/15 を過ぎます。残作業を減らすか、目標日を変更してください。",
                "このターゲットは開けません。存在しないか、表示できなくなりました。"
            ),
            arrayOf(
                "pt",
                "Por que está em risco",
                "No ritmo atual, a conclusão seria em 22 de dez. de 2026, após a data-alvo de 15 de dez. de 2026. " +
                    "Reduza o trabalho restante ou altere a data-alvo.",
                "Não é possível abrir este alvo. Ele não existe mais ou você não pode mais vê-lo."
            ),
            arrayOf(
                "b+zh+Hans",
                "为何存在风险",
                "按当前进度，预计将在 2026年12月22日 完成，晚于目标日期 2026年12月15日。请减少剩余工作或调整目标日期。",
                "无法打开此交付目标。它已不存在，或你已无法查看。"
            )
        )
    }
}
