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

/** The goal's own sentences, as the screen shows them in the seven languages. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h2000dp-xxhdpi")
class GoalLocalesTest(
    private val language: String,
    private val partOf: String,
    private val archived: String,
    private val nothingInReady: String,
    private val gone: String
) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the target and the archived line read in the person's language`() {
        show(GoalDetails.state(GoalDetails.seats))

        compose.onNodeWithText(partOf).assertIsDisplayed()
        compose.onNodeWithText(archived).assertIsDisplayed()
    }

    @Test
    fun `an empty column reads in the person's language`() {
        show(GoalDetails.state(GoalDetails.empty))

        compose.onNodeWithText(nothingInReady).assertIsDisplayed()
    }

    @Test
    fun `a goal that is gone reads in the person's language`() {
        show(GoalUiState(goalId = 512, gone = true))

        compose.onNodeWithText(gone).assertIsDisplayed()
    }

    private fun show(state: GoalUiState) {
        RuntimeEnvironment.setQualifiers("+$language")
        compose.setContent {
            StrideTheme(darkTheme = false) {
                GoalScreen(state, GoalActions(), timeZone = TimeZone.getTimeZone("UTC"))
            }
        }
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun languages(): List<Array<Any>> = listOf(
            arrayOf(
                "en",
                "Part of Q4 Organizations launch",
                "2 archived",
                "Nothing in Ready.",
                "This goal is gone, or you can no longer see it."
            ),
            arrayOf(
                "de",
                "Teil von Q4 Organizations launch",
                "2 archiviert",
                "Nichts in Bereit.",
                "Dieses Ziel gibt es nicht mehr, oder Sie können es nicht mehr sehen."
            ),
            arrayOf(
                "es",
                "Parte de Q4 Organizations launch",
                "2 archivadas",
                "Nada en Listo.",
                "Este objetivo ya no existe o ya no puedes verlo."
            ),
            arrayOf(
                "fr",
                "Fait partie de Q4 Organizations launch",
                "2 archivées",
                "Rien dans Prêt.",
                "Cet objectif n’existe plus, ou vous ne pouvez plus le voir."
            ),
            arrayOf(
                "ja",
                "Q4 Organizations launch の一部",
                "アーカイブ済み 2 件",
                "準備完了 には何もありません。",
                "このゴールは存在しないか、表示できなくなりました。"
            ),
            arrayOf(
                "pt",
                "Parte de Q4 Organizations launch",
                "2 arquivadas",
                "Nada em Pronto.",
                "Esta meta não existe mais ou você não pode mais vê-la."
            ),
            arrayOf(
                "b+zh+Hans",
                "属于 Q4 Organizations launch",
                "2 个已归档",
                "就绪 中没有任务。",
                "此目标已不存在，或你已无法查看。"
            )
        )
    }
}
