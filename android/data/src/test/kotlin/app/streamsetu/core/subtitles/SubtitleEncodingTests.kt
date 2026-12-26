package app.streamsetu.core.subtitles

import java.nio.charset.Charset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SubtitleEncodingTests {
    private fun srt(line: String) = "1\n00:00:01,000 --> 00:00:02,000\n$line\n\n2\n00:00:03,000 --> 00:00:04,000\n$line\n"
    private fun roundTrip(line: String, charset: String): String {
        val bytes = srt(line).toByteArray(Charset.forName(charset))
        return SubtitleFiles.decode(bytes)
    }
    private fun check(line: String, charset: String) = assertEquals("read as $charset", srt(line), roundTrip(line, charset))

    @Test fun windows1250PolishAndCzech() {
        check("Zażółć gęślą jaźń, to jest zwykły polski tekst napisów", "windows-1250")
        check("Příliš žluťoučký kůň úpěl ďábelské ódy a řekl všem", "windows-1250")
    }
    @Test fun windows1252WesternLanguages() {
        check("Où est la gare ? Je ne sais pas, désolé, c'était très loin", "windows-1252")
        check("¿Dónde está el niño? Está en la cocina con su abuela", "windows-1252")
        check("Schöne Grüße aus Köln, wir sehen uns bald wieder", "windows-1252")
    }
    @Test fun turkishAndBaltic() {
        check("Güneş doğuyor ve çocuklar okula gidiyor, şimdi hazırız", "windows-1254")
        check("Ačiū už viską, žmonės šiandien labai gerai dirbo", "windows-1257")
    }
    @Test fun cyrillicEncodings() {
        check("Привет, как дела у тебя сегодня? Всё хорошо, спасибо", "windows-1251")
        check("Привет, как дела у тебя сегодня? Всё хорошо, спасибо", "KOI8-R")
        check("Привет, как дела у тебя сегодня? Всё хорошо, спасибо", "IBM866")
    }
    @Test fun greekHebrewArabicThai() {
        check("Καλημέρα σας, πώς είστε σήμερα; Είμαι πολύ καλά", "windows-1253")
        check("שלום לכולם, מה שלומכם היום? אני מרגיש טוב מאוד", "windows-1255")
        check("مرحبا بكم جميعا، كيف حالكم اليوم؟ أنا بخير شكرا", "windows-1256")
        check("สวัสดีครับ วันนี้คุณสบายดีไหม ผมสบายดีมาก ขอบคุณ", "x-windows-874")
    }
    /** Not recognised on Android yet (see SubtitleEncoding): such a file is read as Windows-1252 as before, never crashes and never throws. */
    @Test fun eastAsianEncodingsAreNotYetRecognisedButStillRead() {
        val bytes = srt("こんにちは、今日はいい天気ですね").toByteArray(Charset.forName("Shift_JIS"))
        assertTrue(SubtitleFiles.decode(bytes).contains("00:00:01,000 --> 00:00:02,000"))
    }
    @Test fun utf8StaysUtf8() { check("Привет, Zażółć, こんにちは, café", "UTF-8") }
    @Test fun utf16WithoutAByteOrderMarkEitherOrder() {
        check("Hello there, how are you today my friend?", "UTF-16LE")
        check("Hello there, how are you today my friend?", "UTF-16BE")
        check("Привет, как дела у тебя сегодня? Всё хорошо, спасибо", "UTF-16LE")
    }
    @Test fun utf16WithAMarkAndLfOnlyLineEndings() {
        val bytes = byteArrayOf(0xFF.toByte(), 0xFE.toByte()) + srt("Zażółć gęślą").toByteArray(Charsets.UTF_16LE)
        assertTrue(SubtitleFiles.decode(bytes).contains("Zażółć"))
    }
    @Test fun plainAsciiIsUnchanged() { check("Just some plain English text, nothing special", "windows-1252") }
}
