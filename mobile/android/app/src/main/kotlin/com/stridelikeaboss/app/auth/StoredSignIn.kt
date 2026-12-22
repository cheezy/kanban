package com.stridelikeaboss.app.auth

import javax.inject.Qualifier

/**
 * Whether the token store holds a pair, for a reader that must change nothing,
 * as the home screen widget. The app's `SignInStore` answers the same question
 * but wipes the cache as it reads signed out.
 */
@Qualifier
@Retention(AnnotationRetention.BINARY)
internal annotation class StoredSignIn
