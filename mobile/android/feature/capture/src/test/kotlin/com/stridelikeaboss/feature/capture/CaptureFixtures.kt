package com.stridelikeaboss.feature.capture

import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.BoardGroup
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureLoad
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.data.CaptureSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** The boards the New task tests offer, as the Capture artboard's menu draws them. */
internal object Captures {
    private val platform = BoardGroup.Workspace(3, "Platform")
    private val counts = BoardColumn.entries.associateWith { 0 }

    val web = Board(12, "Web app", false, platform, counts, idleAgents = 0)
    val api = Board(13, "API", false, platform, counts, idleAgents = 0)
    val personal = Board(20, "Side projects", false, BoardGroup.Personal, counts, idleAgents = 0)
    val shared = Board(31, "Partner roadmap", false, BoardGroup.Shared, counts, idleAgents = 0)

    val all = listOf(shared, personal, web, api)

    /** The longest title the server takes, in words, so a screenshot wraps it as a person's would. */
    val longestTitle = "Ask legal about the export retention period for each workspace. ".repeat(4).take(255)

    /** The sheet with [boards] answered, [chosen] picked and [title] typed. */
    fun state(
        boards: List<Board> = all,
        chosen: Int? = web.id,
        title: String = "",
        about: String = "",
        kind: CaptureKind = CaptureKind.WORK,
        online: Boolean = true
    ): CaptureUiState = CaptureUiState(
        open = true,
        boards = boards,
        boardId = chosen,
        kind = kind,
        title = title,
        about = about,
        answered = true,
        online = online
    )
}

/**
 * A [CaptureSource] whose loads and saves wait until a test answers them, with
 * a network the test switches. Its last board is [Captures.personal], not the
 * sheet's own default of none, so a test of the remembered board fails when
 * the read is dropped.
 */
internal class FakeCaptureSource(online: Boolean = true) : CaptureSource {
    val network = MutableStateFlow(online)
    var last: Int? = Captures.personal.id
    val loads = mutableListOf<CompletableDeferred<CaptureLoad>>()
    val saves = mutableListOf<Save>()

    override suspend fun boards(): CaptureLoad {
        val load = CompletableDeferred<CaptureLoad>()
        loads += load
        return load.await()
    }

    override suspend fun save(boardId: Int, kind: CaptureKind, title: String, description: String): CaptureResult {
        val save = Save(boardId, kind, title, description)
        saves += save
        return save.result.await()
    }

    override suspend fun lastBoard(): Int? = last

    override fun online(): Flow<Boolean> = network

    /** Answers the latest boards load with [boards]. */
    fun answer(boards: List<Board> = Captures.all) {
        loads.last().complete(CaptureLoad.Loaded(boards))
    }

    /** One save waiting for its answer. */
    class Save(val boardId: Int, val kind: CaptureKind, val title: String, val description: String) {
        val result = CompletableDeferred<CaptureResult>()
    }
}
