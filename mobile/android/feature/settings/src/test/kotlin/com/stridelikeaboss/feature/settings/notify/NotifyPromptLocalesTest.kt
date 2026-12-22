package com.stridelikeaboss.feature.settings.notify

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import com.stridelikeaboss.core.designsystem.StrideTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The example notifications and the quiet hours, as the prompt shows them in the seven languages. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class NotifyPromptLocalesTest(
    private val language: String,
    private val label: String,
    private val samples: List<String>,
    private val quietHours: String,
    private val held: String
) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the example notifications read in the person's language`() {
        show()

        // The picture hides its own words from TalkBack, so they are read off the unmerged tree.
        val missing = samples.filter { sample ->
            compose.onAllNodes(hasText(sample), useUnmergedTree = true)
                .fetchSemanticsNodes()
                .isEmpty()
        }
        assertEquals(emptyList<String>(), missing)
    }

    @Test
    fun `TalkBack names the examples in the person's language`() {
        show()

        compose.onNodeWithContentDescription(label).assertIsDisplayed()
    }

    @Test
    fun `the quiet hours read in the person's language`() {
        show()

        compose.onNodeWithText(quietHours, substring = true).assertIsDisplayed()
        compose.onNodeWithText(held).assertIsDisplayed()
    }

    private fun show() {
        RuntimeEnvironment.setQualifiers("+$language")
        compose.setContent {
            StrideTheme(darkTheme = false) {
                NotifyPromptScreen(
                    NotifyPromptUiState(deviceZone = "America/New_York"),
                    NotifyPromptActions({}, {}, {}, {}, {})
                )
            }
        }
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun languages(): List<Array<Any>> = listOf(
            arrayOf(
                "en",
                "Three example notifications",
                listOf(
                    "W2701 is ready for review",
                    "now",
                    "Holds up 3 tasks",
                    "The claim on W2702 expired",
                    "The after-goal hook failed on G509"
                ),
                "Eastern Time",
                "Updates held in quiet hours arrive when quiet hours end, and decisions wait for one summary then."
            ),
            arrayOf(
                "de",
                "Drei Beispielbenachrichtigungen",
                listOf(
                    "W2701 ist bereit zur Überprüfung",
                    "jetzt",
                    "Blockiert 3 Aufgaben",
                    "Die Übernahme von W2702 ist abgelaufen",
                    "Der After-Goal-Hook von G509 ist fehlgeschlagen"
                ),
                "22:00 bis 07:00, Nordamerikanische Ostküstenzeit",
                "Aktualisierungen aus den Ruhezeiten kommen an, wenn die Ruhezeiten enden, und Entscheidungen " +
                    "warten auf eine einzige Zusammenfassung zu diesem Zeitpunkt."
            ),
            arrayOf(
                "es",
                "Tres notificaciones de ejemplo",
                listOf(
                    "W2701 está listo para revisión",
                    "ahora",
                    "Bloquea 3 tareas",
                    "La reclamación de W2702 expiró",
                    "Falló el hook after-goal de G509"
                ),
                "De 22:00 a 7:00, hora oriental",
                "Las novedades retenidas en las horas de silencio llegan cuando estas terminan, y las decisiones " +
                    "esperan a un único resumen en ese momento."
            ),
            arrayOf(
                "fr",
                "Trois exemples de notifications",
                listOf(
                    "W2701 est prêt pour la revue",
                    "maintenant",
                    "Bloque 3 tâches",
                    "La prise en charge de W2702 a expiré",
                    "Échec du hook after-goal de G509"
                ),
                "De 22:00 à 07:00, heure de l’Est nord-américain",
                "Les mises à jour retenues pendant les heures calmes arrivent quand celles-ci se terminent, et les " +
                    "décisions attendent un récapitulatif unique à ce moment-là."
            ),
            arrayOf(
                "ja",
                "3 件の通知の例",
                listOf(
                    "W2701 のレビュー準備ができました",
                    "今",
                    "3 件のタスクを止めています",
                    "W2702 の担当期限が切れました",
                    "G509 の after-goal フックが失敗しました"
                ),
                "22:00〜7:00、アメリカ東部時間",
                "おやすみ時間中の更新情報はおやすみ時間の終了時に届き、判断が必要なことはそのときにまとめて1件で通知されます。"
            ),
            arrayOf(
                "pt",
                "Três notificações de exemplo",
                listOf(
                    "W2701 está pronto para revisão",
                    "agora",
                    "Bloqueia 3 tarefas",
                    "A reivindicação de W2702 expirou",
                    "O hook after-goal de G509 falhou"
                ),
                "De 22:00 a 07:00, Horário do Leste",
                "As atualizações retidas no horário de silêncio chegam quando ele termina, e as decisões aguardam " +
                    "um único resumo nesse momento."
            ),
            arrayOf(
                "b+zh+Hans",
                "三条示例通知",
                listOf(
                    "W2701 已可审阅",
                    "现在",
                    "阻塞了 3 个任务",
                    "W2702 的认领已过期",
                    "G509 的 after-goal 钩子执行失败"
                ),
                "北美东部时间",
                "免打扰时段内的动态会在时段结束时送达，需要决定的事项则等待届时的一条汇总。"
            )
        )
    }
}
