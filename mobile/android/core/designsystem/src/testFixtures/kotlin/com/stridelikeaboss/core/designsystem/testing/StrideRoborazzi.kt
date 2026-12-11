package com.stridelikeaboss.core.designsystem.testing

import com.dropbox.differ.SimpleImageComparator
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions

/**
 * The Roborazzi options every screenshot test uses. Both tolerances are the
 * values the Roborazzi convention plugin sets (StrideAndroid in build-logic)
 * and hands to the test JVM; no test passes its own.
 */
@OptIn(ExperimentalRoborazziApi::class)
public object StrideRoborazzi {
    private const val THRESHOLD_PROPERTY = "stride.roborazzi.changeThreshold"
    private const val MAX_THRESHOLD = 0.01f
    private const val DISTANCE_PROPERTY = "stride.roborazzi.colorDistance"
    private const val MAX_DISTANCE = 0.02f

    public val options: RoborazziOptions by lazy {
        RoborazziOptions(
            compareOptions =
                RoborazziOptions.CompareOptions(
                    changeThreshold = property(THRESHOLD_PROPERTY, MAX_THRESHOLD),
                    imageComparator = SimpleImageComparator(maxDistance = property(DISTANCE_PROPERTY, MAX_DISTANCE))
                )
        )
    }

    private fun property(name: String, max: Float): Float {
        val value =
            checkNotNull(System.getProperty(name)?.toFloatOrNull()) {
                "$name is not set: apply the stride.android.roborazzi convention plugin to this module."
            }
        check(value in 0f..max) { "$name must be between 0 and $max, not $value." }
        return value
    }
}
