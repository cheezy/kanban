package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.PromoteResult
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.testing.StrideRoborazzi
import java.util.TimeZone
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The Boards screen as the Board and BoardPromote artboards draw it on
 * Android: its browse states, goal cards over their tasks, and a Backlog
 * with a pick and the promote bar, offline with picks, while it moves them,
 * after a move and after a refusal.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class BoardsScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    @Config(qualifiers = PHONE)
    fun boardPhoneLight() = capture(darkTheme = false, state = BOARD)

    @Test
    @Config(qualifiers = PHONE)
    fun boardPhoneDark() = capture(darkTheme = true, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun boardPhoneLightLargestText() = capture(darkTheme = false, state = BOARD, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun boardPhoneDarkLargestText() = capture(darkTheme = true, state = BOARD, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun boardTabletLight() = capture(darkTheme = false, state = BOARD)

    @Test
    @Config(qualifiers = TABLET)
    fun boardTabletDark() = capture(darkTheme = true, state = BOARD)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun boardTabletLightLargestText() = capture(darkTheme = false, state = BOARD, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun boardTabletDarkLargestText() = capture(darkTheme = true, state = BOARD, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun donePhoneLight() = capture(darkTheme = false, state = DONE)

    @Test
    @Config(qualifiers = PHONE)
    fun donePhoneDark() = capture(darkTheme = true, state = DONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun donePhoneLightLargestText() = capture(darkTheme = false, state = DONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun donePhoneDarkLargestText() = capture(darkTheme = true, state = DONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun doneTabletLight() = capture(darkTheme = false, state = DONE)

    @Test
    @Config(qualifiers = TABLET)
    fun doneTabletDark() = capture(darkTheme = true, state = DONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun doneTabletLightLargestText() = capture(darkTheme = false, state = DONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun doneTabletDarkLargestText() = capture(darkTheme = true, state = DONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun readOnlyPhoneLight() = capture(darkTheme = false, state = READ_ONLY)

    @Test
    @Config(qualifiers = PHONE)
    fun readOnlyPhoneDark() = capture(darkTheme = true, state = READ_ONLY)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun readOnlyPhoneLightLargestText() = capture(darkTheme = false, state = READ_ONLY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun readOnlyPhoneDarkLargestText() = capture(darkTheme = true, state = READ_ONLY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun readOnlyTabletLight() = capture(darkTheme = false, state = READ_ONLY)

    @Test
    @Config(qualifiers = TABLET)
    fun readOnlyTabletDark() = capture(darkTheme = true, state = READ_ONLY)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun readOnlyTabletLightLargestText() = capture(darkTheme = false, state = READ_ONLY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun readOnlyTabletDarkLargestText() = capture(darkTheme = true, state = READ_ONLY, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = PHONE)
    fun gonePhoneDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun gonePhoneDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletLight() = capture(darkTheme = false, state = GONE)

    @Test
    @Config(qualifiers = TABLET)
    fun goneTabletDark() = capture(darkTheme = true, state = GONE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletLightLargestText() = capture(darkTheme = false, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goneTabletDarkLargestText() = capture(darkTheme = true, state = GONE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun offlinePhoneDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun offlinePhoneDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletLight() = capture(darkTheme = false, state = OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun offlineTabletDark() = capture(darkTheme = true, state = OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletLightLargestText() = capture(darkTheme = false, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun offlineTabletDarkLargestText() = capture(darkTheme = true, state = OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun noBoardsPhoneLight() = capture(darkTheme = false, state = NO_BOARDS)

    @Test
    @Config(qualifiers = PHONE)
    fun noBoardsPhoneDark() = capture(darkTheme = true, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noBoardsPhoneLightLargestText() = capture(darkTheme = false, state = NO_BOARDS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun noBoardsPhoneDarkLargestText() = capture(darkTheme = true, state = NO_BOARDS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun noBoardsTabletLight() = capture(darkTheme = false, state = NO_BOARDS)

    @Test
    @Config(qualifiers = TABLET)
    fun noBoardsTabletDark() = capture(darkTheme = true, state = NO_BOARDS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noBoardsTabletLightLargestText() = capture(darkTheme = false, state = NO_BOARDS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun noBoardsTabletDarkLargestText() = capture(darkTheme = true, state = NO_BOARDS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingPhoneDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingPhoneDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletLight() = capture(darkTheme = false, state = LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingTabletDark() = capture(darkTheme = true, state = LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletLightLargestText() = capture(darkTheme = false, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingTabletDarkLargestText() = capture(darkTheme = true, state = LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun menuPhoneLight() = capture(darkTheme = false, state = MENU)

    @Test
    @Config(qualifiers = PHONE)
    fun menuPhoneDark() = capture(darkTheme = true, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun menuPhoneLightLargestText() = capture(darkTheme = false, state = MENU, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun menuPhoneDarkLargestText() = capture(darkTheme = true, state = MENU, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun menuTabletLight() = capture(darkTheme = false, state = MENU)

    @Test
    @Config(qualifiers = TABLET)
    fun menuTabletDark() = capture(darkTheme = true, state = MENU)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun menuTabletLightLargestText() = capture(darkTheme = false, state = MENU, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun menuTabletDarkLargestText() = capture(darkTheme = true, state = MENU, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun movedPhoneLight() = capture(darkTheme = false, state = MOVED)

    @Test
    @Config(qualifiers = PHONE)
    fun movedPhoneDark() = capture(darkTheme = true, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun movedPhoneLightLargestText() = capture(darkTheme = false, state = MOVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun movedPhoneDarkLargestText() = capture(darkTheme = true, state = MOVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun movedTabletLight() = capture(darkTheme = false, state = MOVED)

    @Test
    @Config(qualifiers = TABLET)
    fun movedTabletDark() = capture(darkTheme = true, state = MOVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun movedTabletLightLargestText() = capture(darkTheme = false, state = MOVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun movedTabletDarkLargestText() = capture(darkTheme = true, state = MOVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun promoteOfflinePhoneLight() = capture(darkTheme = false, state = PROMOTE_OFFLINE)

    @Test
    @Config(qualifiers = PHONE)
    fun promoteOfflinePhoneDark() = capture(darkTheme = true, state = PROMOTE_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun promoteOfflinePhoneLightLargestText() = capture(darkTheme = false, state = PROMOTE_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun promoteOfflinePhoneDarkLargestText() = capture(darkTheme = true, state = PROMOTE_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun promoteOfflineTabletLight() = capture(darkTheme = false, state = PROMOTE_OFFLINE)

    @Test
    @Config(qualifiers = TABLET)
    fun promoteOfflineTabletDark() = capture(darkTheme = true, state = PROMOTE_OFFLINE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun promoteOfflineTabletLightLargestText() =
        capture(darkTheme = false, state = PROMOTE_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun promoteOfflineTabletDarkLargestText() = capture(darkTheme = true, state = PROMOTE_OFFLINE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun refusedPhoneLight() = capture(darkTheme = false, state = REFUSED)

    @Test
    @Config(qualifiers = PHONE)
    fun refusedPhoneDark() = capture(darkTheme = true, state = REFUSED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun refusedPhoneLightLargestText() = capture(darkTheme = false, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun refusedPhoneDarkLargestText() = capture(darkTheme = true, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun refusedTabletLight() = capture(darkTheme = false, state = REFUSED)

    @Test
    @Config(qualifiers = TABLET)
    fun refusedTabletDark() = capture(darkTheme = true, state = REFUSED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun refusedTabletLightLargestText() = capture(darkTheme = false, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun refusedTabletDarkLargestText() = capture(darkTheme = true, state = REFUSED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun goalsPhoneLight() = capture(darkTheme = false, state = GOALS)

    @Test
    @Config(qualifiers = PHONE)
    fun goalsPhoneDark() = capture(darkTheme = true, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalsPhoneLightLargestText() = capture(darkTheme = false, state = GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalsPhoneDarkLargestText() = capture(darkTheme = true, state = GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goalsTabletLight() = capture(darkTheme = false, state = GOALS)

    @Test
    @Config(qualifiers = TABLET)
    fun goalsTabletDark() = capture(darkTheme = true, state = GOALS)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalsTabletLightLargestText() = capture(darkTheme = false, state = GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalsTabletDarkLargestText() = capture(darkTheme = true, state = GOALS, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun goalPickedPhoneLight() = capture(darkTheme = false, state = GOAL_PICKED)

    @Test
    @Config(qualifiers = PHONE)
    fun goalPickedPhoneDark() = capture(darkTheme = true, state = GOAL_PICKED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalPickedPhoneLightLargestText() = capture(darkTheme = false, state = GOAL_PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun goalPickedPhoneDarkLargestText() = capture(darkTheme = true, state = GOAL_PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun goalPickedTabletLight() = capture(darkTheme = false, state = GOAL_PICKED)

    @Test
    @Config(qualifiers = TABLET)
    fun goalPickedTabletDark() = capture(darkTheme = true, state = GOAL_PICKED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalPickedTabletLightLargestText() = capture(darkTheme = false, state = GOAL_PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun goalPickedTabletDarkLargestText() = capture(darkTheme = true, state = GOAL_PICKED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun nothingSavedPhoneDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun nothingSavedPhoneDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletLight() = capture(darkTheme = false, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun nothingSavedTabletDark() = capture(darkTheme = true, state = NOTHING_SAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletLightLargestText() = capture(darkTheme = false, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun nothingSavedTabletDarkLargestText() = capture(darkTheme = true, state = NOTHING_SAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun columnLoadingPhoneLight() = capture(darkTheme = false, state = COLUMN_LOADING)

    @Test
    @Config(qualifiers = PHONE)
    fun columnLoadingPhoneDark() = capture(darkTheme = true, state = COLUMN_LOADING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun columnLoadingPhoneLightLargestText() = capture(darkTheme = false, state = COLUMN_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun columnLoadingPhoneDarkLargestText() = capture(darkTheme = true, state = COLUMN_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun columnLoadingTabletLight() = capture(darkTheme = false, state = COLUMN_LOADING)

    @Test
    @Config(qualifiers = TABLET)
    fun columnLoadingTabletDark() = capture(darkTheme = true, state = COLUMN_LOADING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun columnLoadingTabletLightLargestText() = capture(darkTheme = false, state = COLUMN_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun columnLoadingTabletDarkLargestText() = capture(darkTheme = true, state = COLUMN_LOADING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun columnUnsavedPhoneLight() = capture(darkTheme = false, state = COLUMN_UNSAVED)

    @Test
    @Config(qualifiers = PHONE)
    fun columnUnsavedPhoneDark() = capture(darkTheme = true, state = COLUMN_UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun columnUnsavedPhoneLightLargestText() = capture(darkTheme = false, state = COLUMN_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun columnUnsavedPhoneDarkLargestText() = capture(darkTheme = true, state = COLUMN_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun columnUnsavedTabletLight() = capture(darkTheme = false, state = COLUMN_UNSAVED)

    @Test
    @Config(qualifiers = TABLET)
    fun columnUnsavedTabletDark() = capture(darkTheme = true, state = COLUMN_UNSAVED)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun columnUnsavedTabletLightLargestText() = capture(darkTheme = false, state = COLUMN_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun columnUnsavedTabletDarkLargestText() = capture(darkTheme = true, state = COLUMN_UNSAVED, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun promotingPhoneLight() = capture(darkTheme = false, state = PROMOTING)

    @Test
    @Config(qualifiers = PHONE)
    fun promotingPhoneDark() = capture(darkTheme = true, state = PROMOTING)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun promotingPhoneLightLargestText() = capture(darkTheme = false, state = PROMOTING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun promotingPhoneDarkLargestText() = capture(darkTheme = true, state = PROMOTING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun promotingTabletLight() = capture(darkTheme = false, state = PROMOTING)

    @Test
    @Config(qualifiers = TABLET)
    fun promotingTabletDark() = capture(darkTheme = true, state = PROMOTING)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun promotingTabletLightLargestText() = capture(darkTheme = false, state = PROMOTING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun promotingTabletDarkLargestText() = capture(darkTheme = true, state = PROMOTING, fontScale = LARGEST)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingMorePhoneLight() = capture(darkTheme = false, state = LOADING_MORE)

    @Test
    @Config(qualifiers = PHONE)
    fun loadingMorePhoneDark() = capture(darkTheme = true, state = LOADING_MORE)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingMorePhoneLightLargestText() = capture(darkTheme = false, state = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_PHONE)
    fun loadingMorePhoneDarkLargestText() = capture(darkTheme = true, state = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingMoreTabletLight() = capture(darkTheme = false, state = LOADING_MORE)

    @Test
    @Config(qualifiers = TABLET)
    fun loadingMoreTabletDark() = capture(darkTheme = true, state = LOADING_MORE)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingMoreTabletLightLargestText() = capture(darkTheme = false, state = LOADING_MORE, fontScale = LARGEST)

    @Test
    @Config(qualifiers = GERMAN_TABLET)
    fun loadingMoreTabletDarkLargestText() = capture(darkTheme = true, state = LOADING_MORE, fontScale = LARGEST)

    // The screen, not the root, so the picker's menu window is in the image.
    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(darkTheme: Boolean, state: BoardsUiState, fontScale: Float = 1f) {
        RuntimeEnvironment.setFontScale(fontScale)
        compose.setContent {
            StrideTheme(darkTheme = darkTheme) {
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
                    BoardsScreen(state = state, actions = BoardsActions(), timeZone = UTC)
                }
            }
        }
        compose.waitForIdle()
        captureScreenRoboImage(roborazziOptions = StrideRoborazzi.options)
    }

    private companion object {
        // Tall enough for the whole board, so nothing past the window's edge is left out of the image.
        const val PHONE = "w411dp-h1000dp-xxhdpi"
        const val TABLET = "w1280dp-h900dp-xhdpi"
        const val GERMAN_PHONE = "de-w411dp-h2000dp-xxhdpi"
        const val GERMAN_TABLET = "de-w1280dp-h1600dp-xhdpi"
        const val LARGEST = 2f

        val UTC: TimeZone = TimeZone.getTimeZone("UTC")

        private val backlog = Boards.page(
            cards = listOf(Boards.export, Boards.captured) + Boards.cards(2, from = 2702),
            total = 140,
            nextPage = 2
        )

        val BOARD = Boards.state(page = backlog, picked = setOf(Boards.export.id))

        val DONE = Boards.state(
            page = Boards.page(cards = Boards.cards(3, from = 2650), column = BoardColumn.DONE, total = 128)
        )

        // A board shared from another Organization, its Backlog empty.
        val READ_ONLY = Boards.state(
            page = Boards.page(cards = emptyList(), board = Boards.shared, goals = emptyList())
        )

        // The Goals tweak: two goal cards at their first tasks' places, their tasks set in under them.
        val GOALS = Boards.state(page = Boards.goalsPage())

        // G512 picked with a loose task: its card gets the orange edge, its tasks show picked, and the bar counts it once.
        val GOAL_PICKED = Boards.state(
            page = Boards.goalsPage(),
            picked = setOf(2701),
            pickedGoals = setOf(Boards.seats.id)
        )

        val GONE = Boards.state(page = null, boardId = Boards.api.id, boardGone = true)

        val OFFLINE = Boards.state(page = backlog, online = false)

        val NO_BOARDS = Boards.state(page = null, boards = emptyList())

        val LOADING = BoardsUiState()
        val NOTHING_SAVED = BoardsUiState(online = false)

        // A column whose first page is on its way, and one never opened before the device went offline.
        val COLUMN_LOADING = Boards.state(page = null)
        val COLUMN_UNSAVED = Boards.state(page = null, online = false)

        // The move on its way: the promote bar waits for its answer.
        val PROMOTING = BOARD.copy(promoting = true)

        // The next page on its way: Show more waits for it.
        val LOADING_MORE = Boards.state(page = backlog).copy(loadingMore = true)

        val MENU = Boards.state(page = backlog).copy(menuOpen = true)

        // Two tasks moved and one was already in Ready; the picks are cleared.
        val MOVED = Boards.state(page = backlog, notice = PromoteNotice.of(PromoteResult.Moved(2, 1)))

        // Offline with two picked: the checks stay, Move is disabled and the bar says why.
        val PROMOTE_OFFLINE = Boards.state(
            page = backlog,
            online = false,
            picked = setOf(Boards.export.id, Boards.captured.id),
            needsReview = true
        )

        // Ready's WIP limit refused the move: the picks and the switch stay for another try.
        val REFUSED = Boards.state(
            page = backlog,
            picked = setOf(Boards.export.id, Boards.captured.id),
            needsReview = true,
            notice = PromoteNotice.of(PromoteResult.Full)
        )
    }
}
