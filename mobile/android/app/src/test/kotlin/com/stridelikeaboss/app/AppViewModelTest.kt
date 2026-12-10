package com.stridelikeaboss.app

import app.cash.turbine.test
import com.stridelikeaboss.core.network.UpdateRequired
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

class AppViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `an accepted version leaves the root to the sign-in`() {
        assertEquals(AppUiState.UpToDate, AppUiState.of(null))
    }

    @Test
    fun `a refused version shows Update required with its link`() {
        assertEquals(AppUiState.UpdateRequired(LINK), AppUiState.of(UpdateRequired(LINK)))
    }

    @Test
    fun `the root shows Update required once the server refuses the version`() = runTest(main) {
        val required = MutableStateFlow<UpdateRequired?>(null)
        val viewModel = AppViewModel(required)

        viewModel.uiState.test {
            assertEquals(AppUiState.UpToDate, awaitItem())
            required.value = UpdateRequired(LINK)
            assertEquals(AppUiState.UpdateRequired(LINK), awaitItem())
            expectNoEvents()
        }
    }

    @Test
    fun `a refusal that came before the root starts shows at once`() = runTest(main) {
        val viewModel = AppViewModel(MutableStateFlow(UpdateRequired(LINK)))

        viewModel.uiState.test {
            assertEquals(AppUiState.UpdateRequired(LINK), awaitItem())
            expectNoEvents()
        }
    }

    private companion object {
        const val LINK = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
    }
}
