package com.stridelikeaboss.core.designsystem.testing

import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions

/**
 * The Roborazzi options every screenshot test uses. The comparison tolerance
 * is the single value the Roborazzi convention plugin sets
 * (StrideAndroid.ROBORAZZI_CHANGE_THRESHOLD in build-logic) and hands to the
 * test JVM; no test passes its own.
 */
@OptIn(ExperimentalRoborazziApi::class)
public object StrideRoborazzi {
    private const val PROPERTY = "stride.roborazzi.changeThreshold"
    private const val MAX_THRESHOLD = 0.01f

    public val options: RoborazziOptions by lazy {
        RoborazziOptions(compareOptions = RoborazziOptions.CompareOptions(changeThreshold = threshold()))
    }

    private fun threshold(): Float {
        val value =
            checkNotNull(System.getProperty(PROPERTY)?.toFloatOrNull()) {
                "$PROPERTY is not set: apply the stride.android.roborazzi convention plugin to this module."
            }
        check(value in 0f..MAX_THRESHOLD) { "The Roborazzi tolerance must be between 0 and 1%, not $value." }
        return value
    }
}
