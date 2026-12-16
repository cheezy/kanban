package com.stridelikeaboss.feature.review

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The Approved toast's and the large-change guard's text models. */
@RunWith(AndroidJUnit4::class)
class ApproveStateTest {
    @Test
    fun `an approval nothing waited on reads Approved alone`() {
        assertEquals(ReviewText(DesignR.string.review_approved), ApprovedNotice(emptyList()).text(Locale.ENGLISH))
    }

    @Test
    fun `an approval names the tasks it lets start`() {
        assertEquals(
            ReviewText(DesignR.string.review_approved_can_start, listOf("W2702 and W2703")),
            ApprovedNotice(listOf("W2702", "W2703")).text(Locale.ENGLISH)
        )
    }

    @Test
    fun `a size with uncounted files reads its changed lines alone`() {
        assertEquals(
            ReviewText(DesignR.plurals.review_large_lines, listOf(652), 652),
            ReviewSize(files = 0, filesUnknown = true, changedLines = 652).text()
        )
    }

    @Test
    fun `a counted size reads its files and its changed lines`() {
        val files = ReviewText(DesignR.plurals.review_queue_files, listOf(14), 14)
        val lines = ReviewText(DesignR.plurals.review_large_lines, listOf(652), 652)

        assertEquals(
            ReviewText(DesignR.string.review_large_size, listOf(files, lines)),
            ReviewSize(files = 14, filesUnknown = false, changedLines = 652).text()
        )
    }
}
