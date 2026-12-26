package app.streamsetu.core.subtitles

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction

/**
 * Finds the text encoding of a downloaded subtitle that has no byte-order mark. The order is: UTF-16 without a mark (one byte of every pair is mostly zero), valid UTF-8, then the
 * legacy code pages, each tried strictly; the one whose letters fit its script best wins. Latin code pages are told apart by the letters their languages use (Polish ą ę ł against
 * French é è ç and so on), the others by their script. East Asian code pages (Shift-JIS, EUC-JP, GBK, Big5, EUC-KR) are not recognised here yet, because telling them from single-byte pages needs word-frequency data the phone app does not carry; such a file is read as Windows-1252, exactly as before. A file that fits nothing is read as Windows-1252 too, so nothing that worked stops working.
 */
internal object SubtitleEncoding {
    private class Candidate(val name: String, val score: (String) -> Double)


    private fun share(text: String, set: String): Double {
        var high = 0; var hit = 0
        for (c in text) if (c.code > 0x7F) { high++; if (set.indexOf(c) >= 0) hit++ }
        return if (high == 0) 0.0 else hit.toDouble() / high
    }
    /** The share of ALL letters in the text that belong to one script: Latin text with a few high bytes read as Cyrillic is mostly Latin and scores low. */
    private fun scriptShare(text: String, block: (Char) -> Boolean): Double {
        var letters = 0; var hit = 0
        for (c in text) if (c.isLetter()) { letters++; if (block(c)) hit++ }
        return if (letters < 4) 0.0 else hit.toDouble() / letters
    }
    /** The most frequent letters of each script (Russian, Greek, Hebrew, Arabic, Thai). Text of the right script and code page is full of them; a wrong code page is not. */
    private const val topCyrillic = "оеаинтсрвлкмОЕАИНТСРВЛКМ"
    private const val topGreek = "αοειτνσρηυκμπλ"
    private const val topHebrew = "יוהלארבתמנשד"
    private const val topArabic = "الينمورتبهعدف"
    private const val topThai = "านรอกงมยตวดทบแ"
    private fun plausible(text: String, top: String): Double {
        var letters = 0; var hit = 0
        for (c in text) if (c.isLetter() && c.code > 0x7F) { letters++; if (top.indexOf(c) >= 0) hit++ }
        return if (letters == 0) 0.0 else minOf(1.0, hit.toDouble() / letters / 0.4)
    }
    /** Hebrew has five letters (ך ם ן ף ץ) written only at the end of a word: a reading in which words end in them is Hebrew. */
    private fun hebrewFinalForms(t: String): Double {
        for (i in t.indices) if (t[i] in "ךםןףץ" && (i + 1 == t.length || !t[i + 1].isLetter())) return 1.1
        return 1.0
    }
    private fun cyrillic(c: Char) = c in '\u0400'..'\u04FF'
    private fun greek(c: Char) = c in '\u0370'..'\u03FF'
    private fun hebrew(c: Char) = c in '\u05D0'..'\u05EA'
    private fun arabic(c: Char) = c in '\u0621'..'\u064A'
    private fun thai(c: Char) = c in '\u0E01'..'\u0E5B'
    private fun kana(c: Char) = c in '\u3040'..'\u30FF'
    private fun han(c: Char) = c in '\u4E00'..'\u9FFF'
    private fun hangul(c: Char) = c in '\uAC00'..'\uD7A3'

    /** Lower-case letters are far more common than capitals: a reading that is all capitals is probably a different alphabet's lower case. */
    private fun cyrillicScore(t: String): Double {
        var lower = 0; var upper = 0
        for (c in t) if (cyrillic(c)) { if (c.isLowerCase()) lower++ else upper++ }
        val base = scriptShare(t, ::cyrillic)
        return if (lower + upper == 0) 0.0 else base * (0.5 + 0.5 * lower.toDouble() / (lower + upper)) * plausible(t, topCyrillic)
    }

    private const val westernLetters = "àâçèéêëîïôùûüÿœæáíñóúãõäößåøìòÀÂÇÈÉÊËÎÏÔÙÛÜŸŒÆÁÍÑÓÚÃÕÄÖÅØÌÒ¿¡«»£©°€‘’“”–—…"

    /** Letters that mark one Latin code page and are rare or missing in Western text. */
    private const val distinctCentral = "ąćęłńśźżěščřžťďňőűĄĆĘŁŃŚŹŻĚŠČŘŽŤĎŇŐŰ"
    private const val distinctTurkish = "ğışİĞŞ"
    private const val distinctBaltic = "ąčęėįšųūžāēģīķļņōŗĄČĘĖĮŠŲŪŽĀĒĢĪĶĻŅŌŖ"

    private val candidates: List<Candidate> = listOf(
        Candidate("windows-1252") { val w = share(it, westernLetters); if (w >= 0.9) 0.9 else 0.5 * w + 0.05 },          // the default: all its accented letters are ones Western languages use
        Candidate("windows-1250") { if (share(it, distinctCentral) >= 0.15) 0.5 + share(it, distinctCentral) / 2 else 0.0 },
        Candidate("windows-1254") { if (share(it, distinctTurkish) >= 0.1) 0.5 + share(it, distinctTurkish) / 2 else 0.0 },
        Candidate("windows-1257") { if (share(it, distinctBaltic) >= 0.15) 0.49 + share(it, distinctBaltic) / 2 else 0.0 },
        Candidate("windows-1251") { cyrillicScore(it) },
        Candidate("KOI8-R") { cyrillicScore(it) - 0.001 },
        Candidate("IBM866") { cyrillicScore(it) - 0.002 },
        Candidate("windows-1253") { scriptShare(it, ::greek) * plausible(it, topGreek) },
        Candidate("windows-1255") { scriptShare(it, ::hebrew) * plausible(it, topHebrew) * hebrewFinalForms(it) },
        Candidate("windows-1256") { scriptShare(it, ::arabic) * plausible(it, topArabic) },
        Candidate("x-windows-874") { scriptShare(it, ::thai) * plausible(it, topThai) },
    )

    private fun strict(b: ByteArray, charset: Charset): String? = try {
        charset.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(b)).toString()
    } catch (e: CharacterCodingException) { null }

    /** UTF-16 without a mark: one parity of bytes holds mostly zeros (Latin text) or one constant value. */
    private fun bomlessUtf16(b: ByteArray): Charset? {
        val n = minOf(b.size, 8192) and 1.inv()
        if (n < 8) return null
        var evenZero = 0; var oddZero = 0
        for (i in 0 until n step 2) { if (b[i] == 0.toByte()) evenZero++; if (b[i + 1] == 0.toByte()) oddZero++ }
        val pairs = n / 2
        return when {
            oddZero * 10 >= pairs && evenZero * 2 <= oddZero -> Charsets.UTF_16LE
            evenZero * 10 >= pairs && oddZero * 2 <= evenZero -> Charsets.UTF_16BE
            else -> null
        }
    }

    fun decode(b: ByteArray): String {
        bomlessUtf16(b)?.let { return String(b, it) }
        val clean = b.filter { it >= 0x20 || it == 0x0A.toByte() || it == 0x0D.toByte() || it == 0x09.toByte() || it < 0 }.toByteArray()
        strict(clean, Charsets.UTF_8)?.let { return it }
        var best: String? = null; var bestScore = -1.0
        for (c in candidates) {
            val cs = runCatching { Charset.forName(c.name) }.getOrNull() ?: continue
            val text = strict(clean, cs) ?: continue
            val s = c.score(text)
            if (s > bestScore + 1e-9) { bestScore = s; best = text }          // on equal scores the earlier entry wins
        }
        return best ?: String(clean, Charset.forName("windows-1252"))
    }
}
