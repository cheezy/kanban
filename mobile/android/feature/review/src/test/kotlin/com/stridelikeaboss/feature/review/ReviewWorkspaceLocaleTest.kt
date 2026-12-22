package com.stridelikeaboss.feature.review

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.TimeZone
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.ParameterizedRobolectricTestRunner.Parameters
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The workspace's own words in each language the app ships, and its header, which the longest of them must not squeeze. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w1192dp-h1700dp-xhdpi")
class ReviewWorkspaceLocaleTest(
    private val qualifier: String,
    private val biometric: String,
    private val met: String,
    private val notMet: String,
    private val pick: String
) {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `the biometric line and the criteria's words read in the language`() {
        show(Workspaces.picked)

        compose.onNodeWithText(biometric).assertIsDisplayed()
        compose.onAllNodes(hasContentDescription(met)).assertCountEquals(4)
    }

    @Test
    fun `a criterion not met says so in the language`() {
        show(Workspaces.elsewhere)

        compose.onAllNodes(hasContentDescription(notMet)).assertCountEquals(1)
    }

    @Test
    fun `with nothing picked the workspace asks for a pick in the language`() {
        show(ReviewWorkspaceUiState())

        compose.onNodeWithText(pick).assertIsDisplayed()
    }

    @Test
    fun `the decision buttons leave the title half the header`() {
        show(Workspaces.picked)

        val workspace = compose.onNodeWithTag(ReviewWorkspaceTags.WORKSPACE).fetchSemanticsNode().size.width
        val buttons = compose.onAllNodesWithTag(ReviewWorkspaceTags.HEADER_ACTIONS).fetchSemanticsNodes().single()
        assertTrue(buttons.size.width <= workspace / 2)
    }

    private fun show(state: ReviewWorkspaceUiState) {
        RuntimeEnvironment.setQualifiers("+$qualifier")
        compose.setContent {
            StrideTheme(darkTheme = false) {
                ReviewWorkspaceScreen(
                    state,
                    Workspaces.queue,
                    Workspaces.noActions,
                    timeZone = TimeZone.getTimeZone("UTC")
                )
            }
        }
        compose.waitForIdle()
    }

    companion object {
        @JvmStatic
        @Parameters(name = "{0}")
        fun locales(): List<Array<String>> = listOf(
            arrayOf(
                "en",
                "Approve still asks for a fingerprint or face check.",
                "Met",
                "Not met",
                "Pick a review to see its spec beside its diff."
            ),
            arrayOf(
                "de",
                "Freigeben fragt weiterhin nach Fingerabdruck oder Gesicht.",
                "Erfüllt",
                "Nicht erfüllt",
                "Wählen Sie eine Überprüfung, um ihre Vorgaben neben ihrem Diff zu sehen."
            ),
            arrayOf(
                "es",
                "Aprobar sigue pidiendo tu huella o tu rostro.",
                "Cumplido",
                "No cumplido",
                "Elige una revisión para ver su especificación junto a su diff."
            ),
            arrayOf(
                "fr",
                "Approuver demande toujours votre empreinte ou votre visage.",
                "Rempli",
                "Non rempli",
                "Choisissez une révision pour voir sa spécification à côté de son diff."
            ),
            arrayOf("ja", "承認には引き続き指紋または顔の確認が必要です。", "達成", "未達成", "レビューを選ぶと、仕様と差分が並んで表示されます。"),
            arrayOf(
                "pt",
                "Aprovar continua pedindo sua impressão digital ou seu rosto.",
                "Cumprido",
                "Não cumprido",
                "Escolha uma revisão para ver a especificação ao lado do diff."
            ),
            arrayOf("b+zh+Hans", "批准仍需要验证指纹或面部。", "已达成", "未达成", "选择一个审查，即可并排查看其规格和差异。")
        )
    }
}
