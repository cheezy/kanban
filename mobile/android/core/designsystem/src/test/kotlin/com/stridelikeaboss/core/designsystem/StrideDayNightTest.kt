package com.stridelikeaboss.core.designsystem

import org.junit.Assert.assertSame
import org.junit.Test

/** The two themes' colours, as the home screen widget reads them. */
class StrideDayNightTest {
    @Test
    fun `day holds the light theme's colours`() {
        assertSame(StrideColors.Light, StrideDayNight.day)
    }

    @Test
    fun `night holds the dark theme's colours`() {
        assertSame(StrideColors.Dark, StrideDayNight.night)
    }

    @Test
    fun `the day scheme is the light theme's`() {
        assertSame(StrideLightColorScheme, StrideDayNight.dayScheme)
    }

    @Test
    fun `the night scheme is the dark theme's`() {
        assertSame(StrideDarkColorScheme, StrideDayNight.nightScheme)
    }
}
