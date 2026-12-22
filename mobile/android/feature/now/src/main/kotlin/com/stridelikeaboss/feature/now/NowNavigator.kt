package com.stridelikeaboss.feature.now

import androidx.compose.runtime.Stable

/** Where a Now card's button leaves the screen for, which the app's shell opens. */
public sealed interface NowDestination {
    /** The review screen for [taskId]. */
    public data class Review(val taskId: Int) : NowDestination

    /** The board [boardId], on its Backlog column. */
    public data class Backlog(val boardId: Int) : NowDestination

    /** A page of the Stride server, which opens in the person's browser. */
    public data class Web(val url: String) : NowDestination
}

/** What the Now screen does once at its view model's word. */
internal sealed interface NowEffect {
    /** Leaves Now for [destination]. */
    data class Open(val destination: NowDestination) : NowEffect
}

/** Opens what a Now card's button names. */
@Stable
public fun interface NowNavigator {
    public fun open(destination: NowDestination)
}

/**
 * What the shell tells Now: [start] when the shell shows, signed in, or comes
 * back to the front, [focus] when a tap outside the app asks for Now, and
 * [forget] at a sign-out.
 */
public interface NowSession {
    public fun start()

    /** Closes an open sheet and, with a [cardId], shows every kind and brings that card into view. */
    public fun focus(cardId: String?)

    public fun forget()
}
