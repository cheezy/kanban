package com.stridelikeaboss.app.signin

import android.content.Context
import android.provider.Settings
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.core.auth.DeviceClass
import java.util.TimeZone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowBuild

@RunWith(AndroidJUnit4::class)
class ThisDeviceTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val zone = TimeZone.getDefault()

    @After
    fun restoreTheZone() {
        TimeZone.setDefault(zone)
    }

    private fun nameTheDevice(name: String) {
        Settings.Global.putString(context.contentResolver, Settings.Global.DEVICE_NAME, name)
    }

    @Test
    fun `a window under 600 dp at its shortest is a phone`() {
        assertEquals(DeviceClass.PHONE, ThisDevice.deviceClass(smallestWidthDp = 599))
    }

    @Test
    fun `a window of 600 dp at its shortest is a tablet`() {
        assertEquals(DeviceClass.TABLET, ThisDevice.deviceClass(smallestWidthDp = 600))
    }

    @Test
    @Config(qualifiers = "sw411dp")
    fun `a phone says it is a phone`() {
        assertEquals(DeviceClass.PHONE, ThisDevice.details(context).deviceClass)
    }

    @Test
    @Config(qualifiers = "sw800dp")
    fun `a tablet says it is a tablet`() {
        assertEquals(DeviceClass.TABLET, ThisDevice.details(context).deviceClass)
    }

    @Test
    fun `the name is the one the person gave the device`() {
        nameTheDevice("Ada's Pixel")

        assertEquals("Ada's Pixel", ThisDevice.details(context).name)
    }

    @Test
    fun `a device with no name is called by its model`() {
        ShadowBuild.setModel("Pixel 7")

        assertEquals("Pixel 7", ThisDevice.details(context).name)
    }

    @Test
    @Config(qualifiers = "fr-rCA")
    fun `the model, the versions, the locale and the time zone are the system's`() {
        ShadowBuild.setModel("Pixel 7")
        ShadowBuild.setVersionRelease("14")
        TimeZone.setDefault(TimeZone.getTimeZone("Europe/Paris"))

        val details = ThisDevice.details(context)

        assertEquals(
            listOf("Pixel 7", "14", BuildConfig.VERSION_NAME, "fr-CA", "Europe/Paris"),
            with(details) { listOf(model, osVersion, appVersion, locale, timeZone) }
        )
    }
}
