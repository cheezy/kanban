package com.stridelikeaboss.feature.settings.notify

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.LocalTime
import java.util.Locale
import java.util.TimeZone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The quiet hours' times and zone in words, wherever the device itself is. */
@RunWith(AndroidJUnit4::class)
class QuietHoursTextTest {
    private val deviceZone = TimeZone.getDefault()

    @After
    fun restoreZone() {
        TimeZone.setDefault(deviceZone)
    }

    @Test
    fun `a time reads as the 24-hour clock in German`() {
        assertEquals("22:00", QuietHoursText.time(LocalTime.of(22, 0), Locale.GERMANY, is24Hour = true))
    }

    @Test
    fun `a time reads as the 12-hour clock in American English`() {
        assertEquals("10:00 PM", plain(QuietHoursText.time(LocalTime.of(22, 0), Locale.US, is24Hour = false)))
    }

    @Test
    fun `a time reads as the 24-hour clock in British English`() {
        assertEquals("07:00", QuietHoursText.time(LocalTime.of(7, 0), Locale.UK, is24Hour = true))
    }

    @Test
    fun `a 12-hour device clock wins over a locale that writes 24 hours`() {
        assertEquals("10:00 PM", plain(QuietHoursText.time(LocalTime.of(22, 0), Locale.GERMANY, is24Hour = false)))
    }

    @Test
    fun `a 24-hour device clock wins over a locale that writes 12 hours`() {
        assertEquals("22:00", QuietHoursText.time(LocalTime.of(22, 0), Locale.US, is24Hour = true))
    }

    @Test
    fun `midnight reads as twelve on a 12-hour clock`() {
        assertEquals("12:00 AM", plain(QuietHoursText.time(LocalTime.MIDNIGHT, Locale.US, is24Hour = false)))
    }

    @Test
    fun `a 12-hour clock puts the half of the day first in Japanese`() {
        assertEquals("午後10:00", plain(QuietHoursText.time(LocalTime.of(22, 0), Locale.JAPAN, is24Hour = false)))
    }

    @Test
    fun `a time does not move with a device in a half-hour zone`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Asia/Kolkata"))

        assertEquals("22:30", QuietHoursText.time(LocalTime.of(22, 30), Locale.GERMANY, is24Hour = true))
    }

    @Test
    fun `a time does not move with a device in a quarter-hour zone`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Asia/Kathmandu"))

        assertEquals("06:15", QuietHoursText.time(LocalTime.of(6, 15), Locale.GERMANY, is24Hour = true))
    }

    @Test
    fun `a zone reads by its year-round name`() {
        assertEquals("United Kingdom Time", QuietHoursText.zone("Europe/London", Locale.UK))
    }

    @Test
    fun `a zone reads in the reader's language`() {
        assertEquals("Nordamerikanische Ostküstenzeit", QuietHoursText.zone("America/New_York", Locale.GERMANY))
    }

    @Test
    fun `a half-hour zone reads by its name and not its offset`() {
        assertEquals("India Standard Time", QuietHoursText.zone("Asia/Kolkata", Locale.UK))
    }

    @Test
    fun `a zone Android does not know reads as the server's own id`() {
        assertEquals("Mars/Olympus_Mons", QuietHoursText.zone("Mars/Olympus_Mons", Locale.UK))
    }

    @Test
    fun `an unknown zone never reads as the device's own`() {
        TimeZone.setDefault(TimeZone.getTimeZone("Asia/Kolkata"))

        assertEquals("Nowhere", QuietHoursText.zone("Nowhere", Locale.UK))
    }

    /** Newer Android data puts a narrow no-break space before PM. */
    private fun plain(text: String): String = text.replace('\u202f', ' ')
}
