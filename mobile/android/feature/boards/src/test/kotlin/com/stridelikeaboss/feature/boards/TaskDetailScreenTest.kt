package com.stridelikeaboss.feature.boards

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What the task screen shows for each state, and what its buttons and scroll do. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h800dp-xxhdpi")
class TaskDetailScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private var webs = 0
    private var scrolls = 0

    @Before
    fun checks() {
        compose.enableAccessibilityChecks()
    }

    @Test
    fun `shows criteria, key files and security notes`() {
        show(Tasks.state())

        compose.onNodeWithTag(TaskTags.TITLE).assert(hasText("Add the member table"))
        compose.onNodeWithText("The table lists every member").assertExists()
        compose.onNodeWithText("lib/kanban_web/live/org_live/members.ex").assertExists()
        compose.onNodeWithText("Only organization admins see email addresses").assertExists()
    }

    @Test
    fun `a long description shows whole, its lines included`() {
        show(Tasks.state(task = Tasks.longDescription))

        compose.onNodeWithText(Tasks.LONG_DESCRIPTION).assertExists()
    }

    @Test
    fun `the title is a heading`() {
        show(Tasks.state())

        compose.onNodeWithTag(TaskTags.TITLE).assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
    }

    @Test
    fun `a captured task with no criteria shows the empty line`() {
        show(Tasks.state(task = Tasks.captured))

        compose.onNodeWithText(text(DesignR.string.task_no_criteria)).assertExists()
        compose.onNodeWithText(text(DesignR.string.task_no_description)).assertExists()
        compose.onNodeWithText(text(DesignR.string.task_no_key_files)).assertExists()
        compose.onNodeWithText(text(DesignR.string.task_no_security)).assertExists()
        compose.onNodeWithText(text(DesignR.string.task_no_comments)).assertExists()
        compose.onAllNodesWithTag(TaskTags.OLDER_COMMENTS).assertCountEquals(0)
    }

    @Test
    fun `404 shows the task is gone and offers the web`() {
        show(TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), gone = true))

        compose.onNodeWithText(text(DesignR.string.task_gone)).assertIsDisplayed()
        compose.onNodeWithTag(TaskTags.OPEN_ON_WEB).performClick()
        assertEquals(1, webs)
    }

    @Test
    fun `the web button says where it goes`() {
        show(TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), gone = true))

        val action = compose.onNodeWithTag(TaskTags.OPEN_ON_WEB).fetchSemanticsNode()
            .config[SemanticsActions.OnClick]
        assertEquals(text(DesignR.string.task_open_on_web_hint), action.label)
    }

    @Test
    fun `a gone task with no board cannot open the web`() {
        show(TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID), gone = true))

        compose.onNodeWithTag(TaskTags.OPEN_ON_WEB).assertIsNotEnabled()
    }

    @Test
    fun `opens scrolled to comments`() {
        val many = Tasks.memberTable.copy(comments = Tasks.comments(20))
        show(Tasks.state(task = many, target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true)))

        compose.onNodeWithTag(TaskTags.COMMENTS).assertIsDisplayed()
        compose.onNodeWithTag(TaskTags.COMMENTS_RING).assertExists()
        val list = compose.onNodeWithTag(TaskTags.LIST).fetchSemanticsNode()
        val listTop = list.boundsInRoot.top
        val commentsTop = compose.onNodeWithTag(TaskTags.COMMENTS).fetchSemanticsNode().boundsInRoot.top
        val range = list.config[SemanticsProperties.VerticalScrollAxisRange]
        assertTrue(range.value() > 0f)
        assertTrue(commentsTop - listTop < list.boundsInRoot.height / 4)
        assertEquals(1, scrolls)
    }

    @Test
    fun `a task opened from the board is not ringed or scrolled`() {
        show(Tasks.state())

        compose.onAllNodesWithTag(TaskTags.COMMENTS_RING).assertCountEquals(0)
        compose.onNodeWithTag(TaskTags.TITLE).assertIsDisplayed()
        assertEquals(0, scrolls)
    }

    @Test
    fun `older comments open the web`() {
        show(Tasks.state(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true)))

        compose.onNodeWithTag(TaskTags.OLDER_COMMENTS).performClick()
        assertEquals(1, webs)
    }

    @Test
    fun `an archived task shows the archived notice`() {
        show(Tasks.state(task = Tasks.memberTable.copy(archived = true)))

        compose.onNodeWithText(text(DesignR.string.task_archived)).assertIsDisplayed()
    }

    @Test
    fun `the already-decided flag shows the notice`() {
        show(Tasks.state(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, reviewDecided = true)))

        compose.onNodeWithText(text(DesignR.string.review_already_decided)).assertIsDisplayed()
    }

    @Test
    fun `shows the last 20 comments oldest first`() {
        val many = Tasks.memberTable.copy(comments = Tasks.comments(25))
        show(Tasks.state(task = many, target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID, opensAtComments = true)))

        val shown = compose.onAllNodes(hasText("Comment ", substring = true)).fetchSemanticsNodes()
            .map { node -> node.config[SemanticsProperties.Text].joinToString() }
        assertEquals((6..25).map { number -> "Comment $number" }, shown)
    }

    @Test
    fun `a comment names its author and when it was posted`() {
        show(Tasks.state())

        compose.onNodeWithText("Sam Rivera").assertExists()
        val row = TaskContent(Tasks.memberTable).comments.first()
        val zone = UTC.toZoneId()
        val posted =
            text(DesignR.string.task_comment_posted, row.postedDate(Locale.US, zone), row.postedTime(Locale.US, zone))
        assertTrue(posted.startsWith("Nov 20, 2026 at 9:14"))
        compose.onNodeWithText(posted).assertExists()
    }

    @Test
    fun `offline shows when the task was fetched`() {
        show(Tasks.state(online = false))

        val banner = text(DesignR.string.offline_banner, "")
        val bannerTop = compose.onNode(hasText(banner, substring = true)).fetchSemanticsNode().boundsInRoot.top
        val titleTop = compose.onNodeWithTag(TaskTags.TITLE).fetchSemanticsNode().boundsInRoot.top
        assertTrue(bannerTop < titleTop)
    }

    @Test
    fun `online shows no offline banner`() {
        show(Tasks.state())

        compose.onAllNodes(hasText(text(DesignR.string.offline_banner, ""), substring = true)).assertCountEquals(0)
    }

    @Test
    fun `offline with nothing saved says so`() {
        show(TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID), online = false))

        compose.onNodeWithText(text(DesignR.string.now_offline_nothing)).assertIsDisplayed()
    }

    @Test
    fun `loading is read once`() {
        show(TaskDetailUiState(target = TaskTarget(Tasks.TASK_ID, Tasks.BOARD_ID)))

        compose.onNodeWithTag(TaskTags.LOADING)
            .assert(
                SemanticsMatcher.expectValue(
                    SemanticsProperties.ContentDescription,
                    listOf(text(DesignR.string.task_loading))
                )
            )
    }

    private fun show(state: TaskDetailUiState) {
        compose.setContent {
            StrideTheme(darkTheme = false) {
                TaskDetailScreen(
                    state = state,
                    onOpenOnWeb = { webs += 1 },
                    onDidScroll = { scrolls += 1 },
                    timeZone = UTC
                )
            }
        }
        compose.waitForIdle()
    }

    private fun text(id: Int, vararg args: Any): String =
        ApplicationProvider.getApplicationContext<android.content.Context>().getString(id, *args)

    private companion object {
        val UTC: TimeZone = TimeZone.getTimeZone("UTC")
    }
}
