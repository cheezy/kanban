package com.stridelikeaboss.app.signin

import android.content.Context
import android.os.Build
import android.provider.Settings
import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.DeviceDetails
import java.util.TimeZone

/** What this device tells the server about itself when it signs in. */
internal object ThisDevice {
    /** Android's own line between a phone and a tablet: the window's shortest side, in dp. */
    private const val TABLET_WIDTH_DP = 600

    fun details(context: Context): DeviceDetails {
        val configuration = context.resources.configuration
        return DeviceDetails.of(
            // The name the person gave the device in Settings; some devices keep none.
            name = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME),
            deviceClass = deviceClass(configuration.smallestScreenWidthDp),
            model = Build.MODEL,
            osVersion = Build.VERSION.RELEASE,
            appVersion = BuildConfig.VERSION_NAME,
            locale = configuration.locales[0].toLanguageTag(),
            timeZone = TimeZone.getDefault().id
        )
    }

    fun deviceClass(smallestWidthDp: Int): DeviceClass =
        if (smallestWidthDp >= TABLET_WIDTH_DP) DeviceClass.TABLET else DeviceClass.PHONE
}
