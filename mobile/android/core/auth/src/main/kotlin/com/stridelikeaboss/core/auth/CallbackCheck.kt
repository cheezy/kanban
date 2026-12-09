package com.stridelikeaboss.core.auth

import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URISyntaxException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/**
 * The callback check, in the iOS app's order. The URL is parsed with
 * `java.net.URI` and its raw authority compared with the redirect's host as a
 * string: `android.net.Uri` and OkHttp's `HttpUrl` normalise, and would accept
 * an empty user (`https://@host`) or an explicit `:443`.
 */
internal object CallbackCheck {
    fun check(callback: String, redirect: OAuthRedirect, state: String): CallbackResult {
        val items = itemsIfOwned(callback, redirect, state) ?: return CallbackResult.Failed
        val error = items.single("error")
        if (error != null) return if (error == "access_denied") CallbackResult.Cancelled else CallbackResult.Failed
        if (items.count("error") > 0) return CallbackResult.Failed
        val code = items.single("code")
        return if (code.isNullOrEmpty()) CallbackResult.Failed else CallbackResult.Code(code)
    }

    /**
     * Whether the callback belongs to the attempt: its redirect, and its
     * state, checked before anything else is read, so a made-up callback can
     * neither cancel nor use up a sign-in.
     */
    fun owns(callback: String, redirect: OAuthRedirect, state: String): Boolean =
        itemsIfOwned(callback, redirect, state) != null

    private fun itemsIfOwned(callback: String, redirect: OAuthRedirect, state: String): QueryItems? {
        val uri =
            try {
                URI(callback)
            } catch (_: URISyntaxException) {
                return null
            }
        if (!isRedirect(uri, redirect)) return null
        val items = QueryItems.parse(uri.rawQuery) ?: return null
        return items.takeIf { it.single("state") == state }
    }

    /**
     * Scheme, host and path match exactly: no port, no user (an empty one
     * included), no trailing slash, no look-alike host, and no authority at
     * all for the private-use scheme, not even an empty one (`scheme:///`).
     */
    private fun isRedirect(uri: URI, redirect: OAuthRedirect): Boolean = uri.scheme == redirect.scheme &&
        uri.rawAuthority == redirect.host &&
        uri.rawPath == redirect.path &&
        (redirect.host != null || !uri.rawSchemeSpecificPart.startsWith("//"))
}

/** A query's items, decoded, in order; a name with no `=` has a null value. */
internal class QueryItems private constructor(private val items: List<Pair<String, String?>>) {
    /** The value only when exactly one item has the name, as the iOS check reads it. */
    fun single(name: String): String? = items.filter { it.first == name }.singleOrNull()?.second

    fun count(name: String): Int = items.count { it.first == name }

    fun has(name: String, value: String): Boolean = items.any { it.first == name && it.second == value }

    companion object {
        /** Null when an item is not valid percent-encoding. */
        fun parse(rawQuery: String?): QueryItems? {
            if (rawQuery.isNullOrEmpty()) return QueryItems(emptyList())
            val items =
                rawQuery.split('&').map { item ->
                    val equals = item.indexOf('=')
                    val name =
                        PercentEncoding.decode(if (equals < 0) item else item.substring(0, equals)) ?: return null
                    val value =
                        if (equals < 0) null else PercentEncoding.decode(item.substring(equals + 1)) ?: return null
                    name to value
                }
            return QueryItems(items)
        }
    }
}

/** RFC 3986 percent-encoding: only ALPHA, DIGIT and `-._~` stay as they are, and `+` is never a space. */
internal object PercentEncoding {
    private const val HEX = "0123456789ABCDEF"
    private const val UNRESERVED_MARKS = "-._~"
    private const val NIBBLE = 4
    private const val LOW_NIBBLE = 0x0F
    private const val BYTE = 0xFF

    fun encode(value: String): String = buildString {
        value.toByteArray(Charsets.UTF_8).forEach { byte ->
            val char = (byte.toInt() and BYTE).toChar()
            if (char.isUnreserved()) {
                append(char)
            } else {
                val bits = byte.toInt() and BYTE
                append('%').append(HEX[bits shr NIBBLE]).append(HEX[bits and LOW_NIBBLE])
            }
        }
    }

    /**
     * The value of an ASCII hex digit, or -1. Never `Character.digit`, which
     * also reads Arabic-Indic and fullwidth digits, so `%\u0664\u0661` would
     * decode to `A` (RFC 3986 allows only ASCII HEXDIG).
     */
    private fun hexDigit(char: Char): Int = when (char) {
        in '0'..'9', in 'A'..'F' -> HEX.indexOf(char)
        in 'a'..'f' -> HEX.indexOf(char.uppercaseChar())
        else -> -1
    }

    /** Null when a `%` is not followed by two hex digits or the bytes are not UTF-8. */
    fun decode(value: String): String? {
        val bytes = ByteArrayOutputStream()
        var index = 0
        while (index < value.length) {
            if (value[index] == '%') {
                if (index + 2 >= value.length) return null
                val high = hexDigit(value[index + 1])
                val low = hexDigit(value[index + 2])
                if (high < 0 || low < 0) return null
                bytes.write((high shl NIBBLE) or low)
                index += 3
            } else {
                // A run of plain text is encoded whole: one char at a time would
                // turn each half of a surrogate pair (an emoji) into '?'.
                val end = value.indexOf('%', index).let { if (it < 0) value.length else it }
                bytes.write(value.substring(index, end).toByteArray(Charsets.UTF_8))
                index = end
            }
        }
        val decoder =
            Charsets.UTF_8
                .newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            decoder.decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
        } catch (_: CharacterCodingException) {
            null
        }
    }

    private fun Char.isUnreserved(): Boolean =
        this in 'A'..'Z' || this in 'a'..'z' || this in '0'..'9' || this in UNRESERVED_MARKS
}
