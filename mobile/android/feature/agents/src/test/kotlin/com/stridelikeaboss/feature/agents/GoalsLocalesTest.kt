package com.stridelikeaboss.feature.agents

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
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

/** The Goals side's own words, as the screen shows them in the seven languages. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class GoalsLocalesTest(private val language: String, private val words: Words) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the filters read in the person's language`() {
        show(Goals.state())

        compose.onNodeWithContentDescription(words.group).assertIsDisplayed()
        compose.onNode(inFilters(words.open)).assertIsDisplayed()
        compose.onNode(inFilters(words.done)).assertIsDisplayed()
        compose.onNode(inFilters(words.noTarget)).assertIsDisplayed()
    }

    @Test
    fun `an empty filter reads in the person's language`() {
        show(Goals.state(goals = emptyList()))

        compose.onNodeWithText(words.empty).assertIsDisplayed()
    }

    @Test
    fun `Show more reads in the person's language`() {
        show(Goals.state(nextPage = 2))

        compose.onNodeWithText(words.more).assertIsDisplayed()
    }

    private fun inFilters(label: String) = hasAnyAncestor(hasTestTag(AgentsTags.GOALS_FILTERS)) and hasText(label)

    private fun show(goals: GoalsUiState) {
        RuntimeEnvironment.setQualifiers("+$language")
        compose.setContent {
            StrideTheme(darkTheme = false) {
                AgentsScreen(
                    state = Agents.state(side = AgentsSide.GOALS),
                    targets = TargetsUiState(),
                    goals = goals,
                    actions = AgentsActions(),
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
    }

    data class Words(
        val group: String,
        val open: String,
        val done: String,
        val noTarget: String,
        val empty: String,
        val more: String
    )

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun languages(): List<Array<Any>> = listOf(
            arrayOf(
                "en",
                Words("Filter goals", "Open", "Done", "No target", "No goals match this filter.", "Show more")
            ),
            arrayOf(
                "de",
                Words(
                    "Ziele filtern",
                    "Offen",
                    "Fertig",
                    "Keine Zielvorgabe",
                    "Keine Ziele passen zu diesem Filter.",
                    "Mehr anzeigen"
                )
            ),
            arrayOf(
                "es",
                Words(
                    "Filtrar objetivos",
                    "Abierto",
                    "Hecho",
                    "Sin meta",
                    "Ningún objetivo coincide con este filtro.",
                    "Mostrar más"
                )
            ),
            arrayOf(
                "fr",
                Words(
                    "Filtrer les objectifs",
                    "Ouvert",
                    "Terminé",
                    "Sans cible",
                    "Aucun objectif ne correspond à ce filtre.",
                    "Afficher plus"
                )
            ),
            arrayOf(
                "ja",
                Words(
                    "ゴールを絞り込む",
                    "オープン",
                    "完了",
                    "ターゲットなし",
                    "このフィルターに一致するゴールはありません。",
                    "さらに表示"
                )
            ),
            arrayOf(
                "pt",
                Words(
                    "Filtrar metas",
                    "Aberta",
                    "Concluído",
                    "Sem alvo",
                    "Nenhuma meta corresponde a este filtro.",
                    "Mostrar mais"
                )
            ),
            arrayOf(
                "b+zh+Hans",
                Words("筛选目标", "开放", "完成", "无交付目标", "没有符合此筛选条件的目标。", "显示更多")
            )
        )
    }
}
