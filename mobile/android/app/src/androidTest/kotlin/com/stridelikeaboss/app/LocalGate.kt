package com.stridelikeaboss.app

/** A test that runs as a local gate, through `audit.sh`, before a task completes; android.yml leaves it out. */
@Retention(AnnotationRetention.RUNTIME)
@Target(AnnotationTarget.CLASS)
internal annotation class LocalGate
