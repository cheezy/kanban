package com.stridelikeaboss.core.network

/**
 * Which goals `listMyGoals` returns. The generated client nests this enum
 * inside its blocking API class; this copy keeps that class out of the
 * module's API, and a test checks the two hold the same values.
 */
public enum class GoalFilter(internal val value: String) {
    Open("open"),
    Done("done"),
    NoTarget("no_target")
}
