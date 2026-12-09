package com.stridelikeaboss.core.auth

/**
 * Marks the calls that change the stored pair through [SessionTokens]. Only the
 * API client's refresh (`RefreshCoordinator`) opts in; a module that only
 * reads the pair cannot call them by mistake.
 */
@RequiresOptIn(message = "Only the API client's refresh changes the stored pair through SessionTokens")
@Retention(AnnotationRetention.BINARY)
@Target(AnnotationTarget.FUNCTION)
public annotation class SessionWriter
