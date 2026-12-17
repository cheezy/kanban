package com.stridelikeaboss.app.capture

import com.stridelikeaboss.core.data.Board
import com.stridelikeaboss.core.data.CaptureKind
import com.stridelikeaboss.core.data.CaptureLoad
import com.stridelikeaboss.core.data.CaptureResult
import com.stridelikeaboss.core.data.CaptureSource
import com.stridelikeaboss.core.data.toBoards
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's New task for a stub sign-in, from the shared fixtures: the
 * boards the person can change and a save the fixture answers, keeping no
 * last board and always online, so a stub launch leaves nothing on the device.
 */
internal class StubCapture(private val api: StrideApi) : CaptureSource {
    override suspend fun boards(): CaptureLoad =
        CaptureLoad.Loaded(api.listMyBoards().toBoards().filterNot(Board::readOnly))

    override suspend fun save(boardId: Int, kind: CaptureKind, title: String, description: String): CaptureResult {
        val type = if (kind == CaptureKind.DEFECT) MeCaptureRequest.Type.defect else MeCaptureRequest.Type.work
        api.captureMyTask(MeCaptureRequest(boardId = boardId, type = type, title = title, description = description))
        return CaptureResult.Saved
    }

    override suspend fun lastBoard(): Int? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
