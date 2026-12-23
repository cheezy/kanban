package com.stridelikeaboss.app

import androidx.compose.runtime.Stable
import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.core.network.ShellSummarySource
import com.stridelikeaboss.feature.agents.GoalTitle
import com.stridelikeaboss.feature.boards.TaskTarget
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** What the shell's controls do. */
@Stable
internal interface ShellActions {
    fun select(destination: Destination)

    /** Follows a back gesture; false when the shell has nothing to go back to. */
    fun back(): Boolean

    fun openSettings()

    fun openNewTask()

    fun closeSheet()

    /** Leaves the review picked in the tablet's workspace for the queue alone. */
    fun closeReview()
}

/**
 * Holds the shell's back stacks, sheets and badge, as the iOS app's AppRouter
 * does. It keeps them only while the shell is the screen: any other screen
 * (a sign-out, Update required) clears them, and a summary that set out
 * before the clear is dropped when it lands, so nothing of the last person
 * stays behind. [saved] keeps where the shell was through the app's process
 * ending. Called on the main thread.
 */
internal class AppRouter(saved: SavedStateHandle = SavedStateHandle(), private val summary: ShellSummarySource) :
    ShellActions {
    private val state = MutableStateFlow(ShellState())
    val uiState: StateFlow<ShellState> = state.asStateFlow()

    /** What an ended process left, until the root says whether the person is still signed in. */
    private var restoring: ShellState? = ShellSavedState.read(saved)

    init {
        ShellSavedState.keep(saved) { restoring ?: state.value }
    }

    private var session = 0
    private var request = 0
    private var showing: RootScreen? = null

    /** Whether the shell is the screen. */
    val showsShell: Boolean get() = showing == RootScreen.Shell

    /**
     * Keeps the shell only while [screen] is the shell. Returns true when the
     * shell has just started showing, when its summary is to be loaded. What
     * an ended process left waits behind a blank root, and shows with the
     * shell or is dropped with the person's sign-in.
     */
    fun follow(screen: RootScreen): Boolean {
        val wasShell = showsShell
        showing = screen
        if (screen == RootScreen.Shell) {
            restoring?.let { state.value = it }
            restoring = null
            return !wasShell
        }
        if (screen != RootScreen.Blank) restoring = null
        session += 1
        state.value = ShellState()
        return false
    }

    /**
     * Loads the person's name and the decisions waiting on them; a failed half
     * keeps what showed. An answer that lands after a later request set out,
     * or after a clear, is dropped, so an older answer never replaces a newer one.
     * The device's time zone follows the summary that showed.
     */
    suspend fun refresh() {
        val asked = session
        request += 1
        val mine = request
        val loaded = summary.load()
        if (asked != session || mine != request) return
        state.update { shell ->
            shell.copy(waiting = loaded.waiting ?: shell.waiting, person = loaded.name ?: shell.person)
        }
        summary.tellZone()
    }

    /** Selecting the destination already selected takes it back to its first screen; the others keep their stacks. */
    override fun select(destination: Destination) {
        state.update { shell ->
            if (destination == shell.selected) {
                shell.copy(stacks = shell.stacks + (destination to ShellState.ROOTS.getValue(destination)))
            } else {
                shell.copy(selected = destination)
            }
        }
    }

    /** Pushes [route] onto [destination]'s stack without leaving the selected destination. */
    fun push(route: ShellRoute, destination: Destination) {
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (destination to shell.stacks.getValue(destination) + route))
        }
    }

    /** Opens the review of [taskId] on Now's stack, over the screen Now shows. */
    fun openReview(taskId: Int) {
        state.update { shell ->
            shell.copy(
                selected = Destination.NOW,
                stacks =
                    shell.stacks +
                        (Destination.NOW to shell.stacks.getValue(Destination.NOW) + ShellRoute.Review(taskId))
            )
        }
    }

    /** Opens the review of [taskId] on the selected destination's stack, over the screen it was opened from. */
    fun openReviewHere(taskId: Int) {
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (shell.selected to shell.stack + ShellRoute.Review(taskId)))
        }
    }

    /** Shows the review of [taskId] in place of the review on top, or goes back when [taskId] is null. */
    fun nextReview(taskId: Int?) {
        if (taskId == null) {
            back()
            return
        }
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (shell.selected to shell.stack.dropLast(1) + ShellRoute.Review(taskId)))
        }
    }

    /**
     * Shows the review of [taskId], picked in the Review queue, in place of
     * the one picked before it; the one already picked keeps its file.
     */
    fun pickReview(taskId: Int) {
        state.update { shell -> if (shell.pickedReview == taskId) shell else shell.withPickedReview(taskId) }
    }

    /** Lays file [index] over the picked review of [taskId], which the workspace shows beside it, or none. */
    fun showReviewFile(taskId: Int, index: Int?) {
        state.update { shell -> if (shell.pickedReview == taskId) shell.withPickedReview(taskId, index) else shell }
    }

    /** Shows the review of [next] in the workspace after [taskId]'s, or the queue alone, while that one is still picked. */
    fun pickNextReview(taskId: Int, next: Int?) {
        state.update { shell -> if (shell.pickedReview == taskId) shell.withPickedReview(next) else shell }
    }

    /** Opens a changed file of the review on top, on the selected destination's stack. */
    fun openReviewFile(taskId: Int, index: Int) {
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (shell.selected to shell.stack + ShellRoute.ReviewFile(taskId, index)))
        }
    }

    /** Opens the task [target] names on the selected destination's stack, over the screen it was opened from. */
    fun openTask(target: TaskTarget) {
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (shell.selected to shell.stack + ShellRoute.Task(target)))
        }
    }

    /** Opens the goal [goalId] on the selected destination's stack, over the screen it was opened from. */
    fun openGoal(goalId: Int) {
        state.update { shell ->
            shell.copy(stacks = shell.stacks + (shell.selected to shell.stack + ShellRoute.Goal(goalId)))
        }
    }

    /** Shows the goal [goalId] picked on the Agents board in place of what was picked before it. */
    fun pickGoal(goalId: Int): Unit = pick(ShellRoute.Goal(goalId))

    /** Shows the target [targetId] picked on the Agents board in place of what was picked before it. */
    fun pickTarget(targetId: Int): Unit = pick(ShellRoute.Target(targetId))

    /** On the phone the board shows alone, so there is nothing over it to replace. */
    private fun pick(route: ShellRoute) {
        state.update { shell -> shell.copy(stacks = shell.stacks + (shell.selected to shell.stack.take(1) + route)) }
    }

    /** Keeps the name of the file the file screen shows, for the top bar's title. */
    fun showFileName(name: String?) {
        state.update { shell -> shell.copy(fileName = name) }
    }

    /** Keeps the shown goal's identifier, for the top bar's title. */
    fun showGoalTitle(title: GoalTitle?) {
        state.update { shell -> shell.copy(goalTitle = title) }
    }

    /**
     * Shows the Boards destination's first screen, where Boards shows the
     * board a screen elsewhere sent the person to.
     */
    fun openBoards(): Unit = open(null, Destination.BOARDS)

    /** Shows the Agents destination's first screen, on the side its view model shows. */
    fun openAgents(): Unit = open(null, Destination.AGENTS)

    /**
     * Shows [route], or no more than the first screen, on the destination [on],
     * from its start and with Settings closed. An open New task sheet stays,
     * with what was typed in it.
     */
    fun open(route: ShellRoute?, on: Destination) {
        state.update { shell ->
            shell.copy(
                selected = on,
                stacks = shell.stacks + (on to ShellState.ROOTS.getValue(on) + listOfNotNull(route)),
                settingsOpen = false
            )
        }
    }

    /**
     * Closes Settings, else pops the selected stack, else goes from another
     * destination's first screen to Now. On Now's first screen there is
     * nothing to go back to, and the system leaves the app.
     */
    override fun back(): Boolean {
        val shell = state.value
        val next = when {
            shell.settingsOpen -> shell.copy(settingsOpen = false)
            !shell.atRoot -> shell.copy(stacks = shell.stacks + (shell.selected to shell.stack.dropLast(1)))
            shell.backGoesToNow -> shell.copy(selected = Destination.NOW)
            else -> return false
        }
        state.value = next
        return true
    }

    override fun openSettings() {
        state.update { shell -> shell.copy(settingsOpen = true) }
    }

    override fun openNewTask() {
        state.update { shell -> shell.copy(sheet = ShellSheet.NEW_TASK) }
    }

    override fun closeSheet() {
        state.update { shell -> shell.copy(sheet = null) }
    }

    override fun closeReview() {
        state.update { shell -> shell.withPickedReview(null) }
    }
}
