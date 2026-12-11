package com.stridelikeaboss.feature.now

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Duration
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

// HookDuration's android.icu runs on Robolectric's Android.
@RunWith(AndroidJUnit4::class)
class HookSentenceTest {
    @Test
    fun `a failed hook's sentence gives its exit code and time in the locale's units`() {
        val detail = NowCardDetail.HookFailed(HookExit("1", Duration.ofSeconds(48)))

        assertEquals(
            NowText(DesignR.string.now_hook_failed_exit, listOf("1", "48s")),
            detail.sentence(Locale.ENGLISH)
        )
    }

    @Test
    fun `a failed hook with no exit says only that it failed`() {
        assertEquals(
            NowText(DesignR.string.now_hook_failed),
            NowCardDetail.HookFailed(exit = null).sentence(Locale.ENGLISH)
        )
    }
}
