package com.stridelikeaboss.app

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.StubApp.Companion.HALF_TABLET
import com.stridelikeaboss.app.StubApp.Companion.HALF_UNFOLDED
import com.stridelikeaboss.app.StubApp.Companion.INNER
import com.stridelikeaboss.app.StubApp.Companion.INNER_UPRIGHT
import com.stridelikeaboss.app.StubApp.Companion.OUTER
import com.stridelikeaboss.app.StubApp.Companion.OUTER_ON_ITS_SIDE
import com.stridelikeaboss.app.StubApp.Companion.PHONE
import com.stridelikeaboss.app.StubApp.Companion.PHONE_ON_ITS_SIDE
import com.stridelikeaboss.app.StubApp.Companion.REVIEW_TASK
import com.stridelikeaboss.app.StubApp.Companion.TABLET
import com.stridelikeaboss.app.StubApp.Companion.TABLET_UPRIGHT
import com.stridelikeaboss.app.StubApp.Companion.UNFOLDED
import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The running app as its window turns, folds, splits and resizes: which
 * layout each width gets, and that the picked target, an open task, a draft,
 * a sheet and a file of a review stay through it.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE)
class AdaptiveLayoutTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private val app = StubApp(compose)

    @Test
    @Config(qualifiers = TABLET_UPRIGHT)
    fun `medium and expanded width show the navigation rail`() = signedIn { scenario ->
        app.shows(app.rail)

        scenario.resize(TABLET)

        app.shows(app.rail)
        app.shows(app.tab(Destination.REVIEW))
    }

    @Test
    fun `compact width uses the bottom navigation bar`() = signedIn {
        app.hides(app.rail)
        app.shows(app.tab(Destination.REVIEW))
    }

    @Test
    @Config(qualifiers = "w599dp-h900dp-xhdpi")
    fun `599 dp shows the bar and 600 dp the rail`() = signedIn { scenario ->
        app.hides(app.rail)

        scenario.resize("w600dp-h900dp-xhdpi")

        app.shows(app.rail)
    }

    @Test
    fun `a phone turned on its side shows the rail, and the bar again upright`() = signedIn { scenario ->
        scenario.resize(PHONE_ON_ITS_SIDE)
        app.shows(app.rail)

        scenario.resize(PHONE)
        app.hides(app.rail)
        app.shows(app.tab(Destination.REVIEW))
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `a split screen half of an unfolded foldable shows the bar with the picked target alone`() =
        signedIn { scenario ->
            app.pickTarget()

            scenario.resize(HALF_UNFOLDED)

            app.hides(app.rail)
            app.shows(app.backToTargets)
            app.shows(app.risk)
        }

    @Test
    @Config(qualifiers = TABLET)
    fun `a split screen half of a tablet keeps the rail and both columns`() = signedIn { scenario ->
        app.pickTarget()

        scenario.resize(HALF_TABLET)

        app.shows(app.rail)
        app.shows(app.targetRow)
        app.shows(app.risk)
    }

    @Test
    @Config(qualifiers = HALF_UNFOLDED)
    fun `closing the split screen puts the list beside the target picked in it`() = signedIn { scenario ->
        app.pickTarget()
        app.hides(app.targetRow)

        scenario.resize(UNFOLDED)

        app.shows(app.targetRow)
        app.shows(app.risk)
        app.hides(app.backToTargets)
    }

    @Test
    fun `selection survives a configuration change`() = signedIn { scenario ->
        app.pickTarget()

        scenario.recreate()

        app.shows(app.risk)
        app.shows(app.backToTargets)
    }

    @Test
    fun `a phone turned on its side shows the picked target beside the list`() = signedIn { scenario ->
        app.pickTarget()

        scenario.resize(PHONE_ON_ITS_SIDE)

        app.shows(app.targetRow)
        app.shows(app.risk)
    }

    @Test
    @Config(qualifiers = TABLET)
    fun `a tablet turned upright keeps the task open beside the list`() = signedIn { scenario ->
        app.openTaskOverGoal()

        scenario.resize(TABLET_UPRIGHT)

        app.shows(app.taskTitle)
        app.shows(app.targetRow)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `folding shows the picked target alone, and unfolding puts the list beside it`() = signedIn { scenario ->
        app.pickTarget()

        scenario.resize(PHONE)
        app.shows(app.risk)
        app.shows(app.backToTargets)
        app.hides(app.targetRow)

        scenario.resize(UNFOLDED)
        app.shows(app.risk)
        app.shows(app.targetRow)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `folding with nothing picked shows the list`() = signedIn { scenario ->
        app.openTargets()
        app.shows(app.pickOne)

        scenario.resize(PHONE)

        app.shows(app.targetRow)
        app.hides(app.pickOne)
    }

    @Test
    fun `unfolding with nothing picked asks for a pick beside the list`() = signedIn { scenario ->
        app.openTargets()

        scenario.resize(UNFOLDED)

        app.shows(app.targetRow)
        app.shows(app.pickOne)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `folding with a goal over its target goes back to the target`() = signedIn { scenario ->
        app.openGoal()

        scenario.resize(PHONE)
        app.shows(app.partOfTarget)
        app.tap(hasContentDescription(app.string(DesignR.string.shell_back_to_target)))

        app.shows(app.risk)
    }

    @Test
    fun `a resize keeps the draft, the open sheet and the diff page`() = signedIn { scenario ->
        scenario.onActivity { it.goalNavigator.openReview(REVIEW_TASK) }
        app.tap(hasContentDescription(SECOND_FILE, substring = true) and hasClickAction())
        app.shows(secondFileTitle)

        scenario.resize(TABLET)
        app.shows(secondFileTitle)
        app.shows(hasContentDescription(app.string(DesignR.string.shell_back_to_review)))
        app.tap(hasContentDescription(app.string(DesignR.string.shell_new_task)) and hasClickAction())
        app.draftNewTask(TYPED)

        scenario.resize(PHONE)
        app.keepsNewTask(TYPED)
        app.shows(secondFileTitle)
    }

    @Test
    fun `unfolding keeps the Request changes draft`() = signedIn { scenario ->
        scenario.onActivity { it.goalNavigator.openReview(REVIEW_TASK) }
        app.draftChanges(TYPED)

        scenario.resize(UNFOLDED)

        app.keepsChanges(TYPED)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `folding keeps the Request changes draft`() = signedIn { scenario ->
        scenario.onActivity { it.goalNavigator.openReview(REVIEW_TASK) }
        app.draftChanges(TYPED)

        scenario.resize(PHONE)

        app.keepsChanges(TYPED)
    }

    @Test
    @Config(qualifiers = UNFOLDED)
    fun `folding keeps the Request changes draft of a review opened over a goal`() = signedIn { scenario ->
        app.openGoal()
        scenario.onActivity { it.goalNavigator.openReview(REVIEW_TASK) }
        app.draftChanges(TYPED)

        scenario.resize(PHONE)

        app.keepsChanges(TYPED)
    }

    @Test
    fun `unfolding puts the queue beside the picked review, and folding shows the review alone again`() =
        signedIn { scenario ->
            app.pickReview()
            app.hides(app.reviewRow)

            scenario.resize(UNFOLDED)
            app.shows(app.reviewRow and isSelected())
            app.shows(app.reviewSummary)

            scenario.resize(PHONE)
            app.shows(app.reviewSummary)
            app.hides(app.reviewRow)
        }

    @Test
    @Config(qualifiers = TABLET)
    fun `a tablet turned upright keeps the picked review beside the queue`() = signedIn { scenario ->
        app.pickReview()

        scenario.resize(TABLET_UPRIGHT)

        app.shows(app.reviewRow and isSelected())
        app.shows(app.reviewSummary)
    }

    @Test
    fun `unfolding keeps the Request changes draft of the picked review`() = signedIn { scenario ->
        app.pickReview()
        app.draftChanges(TYPED)

        scenario.resize(UNFOLDED)

        app.keepsChanges(TYPED)
    }

    @Test
    fun `unfolding with a file open shows the review's workspace`() = signedIn { scenario ->
        app.pickReview()
        app.tap(hasContentDescription(SECOND_FILE, substring = true) and hasClickAction())
        app.shows(secondFileTitle)

        scenario.resize(UNFOLDED)

        app.shows(app.reviewRow and isSelected())
        app.shows(app.reviewSummary)
    }

    @Test
    @Config(qualifiers = INNER)
    fun `folding with a file picked shows that file, and unfolding shows it in the workspace again`() =
        signedIn { scenario ->
            app.pickReview()
            app.pickFile(SECOND_FILE)

            scenario.resize(OUTER)
            app.shows(secondFileTitle)
            app.shows(hasContentDescription(app.string(DesignR.string.shell_back_to_review)))

            scenario.resize(INNER)
            app.shows(app.reviewRow and isSelected())
            app.marks(SECOND_FILE)
        }

    @Test
    @Config(qualifiers = INNER)
    fun `a fold and unfold keep the open draft, sheet and diff page`() = signedIn { scenario ->
        app.pickReview()
        app.pickFile(SECOND_FILE)
        app.scrollReviewTo(app.requestChanges)
        app.draftChanges(TYPED)

        scenario.resize(OUTER)
        app.keepsChanges(TYPED)
        app.hides(app.reviewRow)

        scenario.resize(INNER)
        app.keepsChanges(TYPED)
        app.marks(SECOND_FILE)
    }

    @Test
    @Config(qualifiers = INNER)
    fun `Request changes cancelled while folded keeps the picked file, through a resize too`() = signedIn { scenario ->
        app.pickReview()
        app.pickFile(SECOND_FILE)
        app.scrollReviewTo(app.requestChanges)
        app.draftChanges(TYPED)

        scenario.resize(OUTER)
        app.tap(hasText(app.string(DesignR.string.now_reply_cancel)) and hasClickAction())
        app.hides(app.changesField)
        scenario.resize(HALF_UNFOLDED)
        app.shows(app.reviewSummary)

        scenario.resize(INNER)
        app.marks(SECOND_FILE)
    }

    @Test
    @Config(qualifiers = INNER)
    fun `folding with no file picked shows the review`() = signedIn { scenario ->
        app.pickReview()

        scenario.resize(OUTER)

        app.shows(app.reviewSummary)
        app.hides(hasContentDescription(app.string(DesignR.string.shell_back_to_review)))
    }

    @Test
    @Config(qualifiers = INNER)
    fun `the inner display keeps the rail turned either way`() = signedIn { scenario ->
        app.shows(app.rail)

        scenario.resize(INNER_UPRIGHT)

        app.shows(app.rail)
        app.shows(app.tab(Destination.REVIEW))
    }

    @Test
    @Config(qualifiers = OUTER)
    fun `the outer display has the bar upright and the rail on its side`() = signedIn { scenario ->
        app.hides(app.rail)

        scenario.resize(OUTER_ON_ITS_SIDE)

        app.shows(app.rail)
    }

    @Test
    @Config(qualifiers = OUTER)
    fun `unfolding and folding keep an open reply and its draft`() = signedIn { scenario ->
        app.draftReply(TYPED)

        scenario.resize(INNER)
        app.keepsReply(TYPED)

        scenario.resize(OUTER)
        app.keepsReply(TYPED)
    }

    private val secondFileTitle = isHeading() and hasText(SECOND_FILE)

    private fun signedIn(test: (ActivityScenario<MainActivity>) -> Unit) {
        ActivityScenario.launch<MainActivity>(app.launch).use { scenario ->
            app.signIn()
            test(scenario)
        }
    }

    /** Gives the window the size [qualifiers] name, for which Android makes the activity again. */
    private fun ActivityScenario<MainActivity>.resize(qualifiers: String) {
        RuntimeEnvironment.setQualifiers(qualifiers)
        recreate()
    }

    private companion object {
        const val TYPED = "Rotate the keys"
        const val SECOND_FILE = "SignInViewModelTests.swift"
    }
}
