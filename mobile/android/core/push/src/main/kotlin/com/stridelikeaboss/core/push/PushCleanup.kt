package com.stridelikeaboss.core.push

import com.stridelikeaboss.core.network.SessionCleanup

/**
 * Forgets the push token when the server refuses the sign-in. It takes [push]
 * as a function because the registration sends through the API client, which
 * holds this cleanup.
 */
public class PushCleanup(private val push: () -> PushRegistration) : SessionCleanup {
    override suspend fun clearForSignOut() {
        push().forget()
    }
}
