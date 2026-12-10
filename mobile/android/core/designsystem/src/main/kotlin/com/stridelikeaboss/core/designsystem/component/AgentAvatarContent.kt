package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import com.stridelikeaboss.core.designsystem.StrideColors
import java.util.Locale

/**
 * Who an [AgentAvatar] stands for: an agent or a person, by the name the
 * server sends, which TalkBack reads as sent.
 */
@Immutable
public data class AgentAvatarContent(val name: String, val isPerson: Boolean = false) {
    internal val family: AgentFamily
        get() = AgentFamily.of(name, isPerson)

    /** A circle for a person and a square with the size's rounded corners for an agent. */
    internal fun shape(size: AvatarSize): Shape = if (isPerson) CircleShape else RoundedCornerShape(size.cornerRadius)

    /**
     * A person's first and last initials, or an agent's first two letters,
     * upper-cased in [locale]; null when the name has no letters. Counted in
     * code points, so a letter outside the basic plane stays whole.
     */
    internal fun initials(locale: Locale): String? {
        val words = name.split(WHITESPACE).filter { word -> word.codePoints().anyMatch(Character::isLetter) }
        val first = words.firstOrNull() ?: return null
        val letters =
            if (isPerson) {
                listOfNotNull(firstLetter(first), words.drop(1).lastOrNull()?.let(::firstLetter)).joinToString("")
            } else {
                first.codePoints().filter(Character::isLetter).limit(2).toArray().let { String(it, 0, it.size) }
            }
        return letters.uppercase(locale)
    }

    private fun firstLetter(word: String): String? =
        word.codePoints().filter(Character::isLetter).findFirst().let { found ->
            if (found.isPresent) String(Character.toChars(found.asInt)) else null
        }

    private companion object {
        private val WHITESPACE = Regex("\\s+")
    }
}

/** The colour family an avatar takes: the agent's maker, or a person. */
internal enum class AgentFamily {
    Claude,
    Codex,
    Cursor,
    Aider,
    OtherAgent,
    Person;

    internal fun ink(colors: StrideColors): Color = when (this) {
        Claude -> colors.strideOrangeInk
        Codex -> colors.strideVioletInk
        Cursor, Person -> colors.labelBlue
        Aider -> colors.labelGreen
        OtherAgent -> colors.labelGray
    }

    internal fun fill(colors: StrideColors): Color = when (this) {
        Claude -> colors.strideOrangeSoft
        Codex -> colors.strideVioletSoft
        Cursor, Person -> colors.labelBlueSoft
        Aider -> colors.labelGreenSoft
        OtherAgent -> colors.labelGraySoft
    }

    internal companion object {
        internal fun of(name: String, isPerson: Boolean): AgentFamily {
            val lowered = name.lowercase(Locale.ROOT)
            return when {
                isPerson -> Person
                "claude" in lowered -> Claude
                "codex" in lowered -> Codex
                "cursor" in lowered -> Cursor
                "aider" in lowered -> Aider
                else -> OtherAgent
            }
        }
    }
}
