package com.spokenodyssey.app

import android.os.SystemClock
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * AI voice chat started with the glasses' AI button: collects one session's voice data,
 * checks what it is, and turns it into a playable file.
 *
 * Protocol (device logs + LIB_GLASSES_SDK bytecode):
 *  - Every BLE frame is `[0xBC][cmd][len u16 LE][CRC16-Modbus(data) u16 LE][data…]`, and the SDK
 *    hands the WHOLE frame to the app (`AiChatResponse.subData`, `GlassesDeviceNotifyRsp.loadData`).
 *  - Session start: device notify (cmd 0x73) frame `bc 73 02 00 c0 80 03 01`, data `03 01`.
 *  - Session end:   device notify (cmd 0x73) frame `bc 73 02 00 c6 d0 0a 01`, data `0a 01`.
 *    (`c0 80` / `c6 d0` are the CRC16 of `03 01` / `0a 01`.)
 *  - Voice: cmd 0x59 frames `bc 59 28 00 …`, i.e. 40 data bytes each.
 *
 * The iOS QCSDK receives the same frames and feeds them into JieLi's Opus decoder
 * (`JLOpusFormat.defaultFormats`: 16 kHz, mono, 20 ms frames, 40-byte packets, with
 * `hasDataHeader = NO`); only the decoded PCM reaches the app (`didReceiveAIChatVoiceData`).
 * So each 0x59 frame is expected to hold one 40-byte Opus packet (20 ms of speech).
 * [analyse] checks that on the real data instead of assuming it and reports what it found.
 *
 * Everything runs on one background thread, so start, packets and end are handled in order.
 * Logging is per session only (start, end, totals): the SDK already logs every packet.
 */
class GlassesAiChat(
    private val directory: () -> File,
    private val emit: (event: String, data: Map<String, Any?>) -> Unit,
) {
    companion object {
        private const val TAG = "GlassesAiChat"
        private const val CMD_AI_CHAT = 0x59
        private const val HEADER = 6

        /** No end notify this long after the last packet: close the session here. */
        private const val PACKET_GAP_TIMEOUT_MS = 4_000L

        /** A start notify with no voice data at all: close the session after this. */
        private const val NO_DATA_TIMEOUT_MS = 20_000L

        /** 16 kHz × 16-bit × mono = 32 bytes per millisecond. */
        private const val PCM_BYTES_PER_MS = 32
        private const val PCM_SAMPLE_RATE = 16000

        /** Sessions (files) kept on the phone; older ones are deleted. */
        private const val KEEP_SESSIONS = 10
        private val SESSION_FILE = Regex("""^ai-(\d+)""")
    }

    private class Session(val id: Long, val implicit: Boolean) {
        val startedAt: Long = SystemClock.elapsedRealtime()
        val payloads = ArrayList<ByteArray>(600)
        var packets = 0
        var payloadBytes = 0L
        var frameBytes = 0L
        var badFrames = 0
        var crcErrors = 0
    }

    private val executor = Executors.newSingleThreadScheduledExecutor()
    private var session: Session? = null
    private var timeout: ScheduledFuture<*>? = null

    // ───────────────────────────── Input (any thread) ─────────────────────────────

    /** Device notify `03 01`: the user pressed the AI button. */
    fun onSessionStart() = post {
        session?.let { finish(it, "restarted") }
        begin(implicit = false)
    }

    /** One `AiChatResponse.subData` frame (cmd 0x59). */
    fun onPacket(frame: ByteArray) = post {
        val s = session ?: begin(implicit = true)
        s.packets++
        s.frameBytes += frame.size
        payloadOf(frame, s)?.let {
            s.payloads.add(it)
            s.payloadBytes += it.size
        }
        emit("aiChatData", mapOf(
            "sessionId" to s.id,
            "data" to frame,
            "packetCount" to s.packets,
            "bytes" to s.payloadBytes,
        ))
        armTimeout(s, PACKET_GAP_TIMEOUT_MS)
    }

    /** Device notify `0a 01`: the glasses finished the AI session. */
    fun onSessionEnd() = post {
        val s = session
        if (s == null) {
            Log.i(TAG, "AI session end notify without an open session")
            emit("aiChatSessionEnded", mapOf(
                "sessionId" to null,
                "reason" to "glasses",
                "packetCount" to 0,
                "bytes" to 0L,
                "durationMs" to 0L,
            ))
            return@post
        }
        finish(s, "glasses")
    }

    /** The BLE link dropped: close an open session with what arrived so far. */
    fun onDisconnected() = post {
        session?.let { finish(it, "disconnected") }
    }

    fun release() {
        try { executor.shutdownNow() } catch (_: Throwable) {}
    }

    private fun post(block: () -> Unit) {
        try {
            executor.execute {
                try { block() } catch (t: Throwable) { Log.e(TAG, "AI chat error", t) }
            }
        } catch (_: Throwable) {
            // Executor already shut down (plugin detached).
        }
    }

    // ───────────────────────────── Session (executor thread) ─────────────────────────────

    private fun begin(implicit: Boolean): Session {
        val s = Session(System.currentTimeMillis(), implicit)
        session = s
        Log.i(TAG, "AI session started (id=${s.id}${if (implicit) ", first data without a start notify" else ""})")
        emit("aiChatSessionStarted", mapOf("sessionId" to s.id, "implicit" to implicit))
        armTimeout(s, NO_DATA_TIMEOUT_MS)
        return s
    }

    private fun armTimeout(s: Session, delayMs: Long) {
        timeout?.cancel(false)
        timeout = executor.schedule(Runnable {
            try {
                if (session === s) finish(s, if (s.packets == 0) "noData" else "timeout")
            } catch (t: Throwable) {
                Log.e(TAG, "AI chat timeout error", t)
            }
        }, delayMs, TimeUnit.MILLISECONDS)
    }

    /** Data part of a `bc 59 len crc …` frame. Frames that don't match the layout are counted. */
    private fun payloadOf(frame: ByteArray, s: Session): ByteArray? {
        if (frame.size <= HEADER) {
            s.badFrames++
            return null
        }
        val len = (frame[2].toInt() and 0xFF) or ((frame[3].toInt() and 0xFF) shl 8)
        val headerOk = (frame[0].toInt() and 0xFF) == 0xBC &&
            (frame[1].toInt() and 0xFF) == CMD_AI_CHAT &&
            frame.size == HEADER + len
        if (!headerOk) s.badFrames++
        val end = if (HEADER + len in (HEADER + 1)..frame.size) HEADER + len else frame.size
        val payload = frame.copyOfRange(HEADER, end)
        val crc = (frame[4].toInt() and 0xFF) or ((frame[5].toInt() and 0xFF) shl 8)
        if (crc != crc16(payload)) s.crcErrors++
        return payload
    }

    private fun finish(s: Session, reason: String) {
        timeout?.cancel(false)
        timeout = null
        if (session === s) session = null
        val durationMs = SystemClock.elapsedRealtime() - s.startedAt
        Log.i(
            TAG,
            "AI session ended (id=${s.id}, reason=$reason): ${s.packets} packets, " +
                "${s.payloadBytes} data bytes (${s.frameBytes} with headers), ${durationMs} ms, " +
                "bad frames=${s.badFrames}, CRC errors=${s.crcErrors}"
        )
        emit("aiChatSessionEnded", mapOf(
            "sessionId" to s.id,
            "reason" to reason,
            "packetCount" to s.packets,
            "bytes" to s.payloadBytes,
            "durationMs" to durationMs,
        ))
        if (s.payloads.isEmpty()) return
        val result = analyse(s, durationMs)
        Log.i(TAG, "AI session ${s.id} data: ${result["summary"]}")
        emit("aiChatAudioReady", result)
        prune()
    }

    // ───────────────────────────── Analysis ─────────────────────────────

    /**
     * Works out what the session's data is and writes:
     *  - `ai-<id>-payload.bin`: the raw data bytes, back to back (for offline analysis);
     *  - `ai-<id>-raw-as-pcm16k.wav`: the same bytes played as 16 kHz/16-bit/mono PCM (the format
     *    iOS documents for AI voice data) — speech if the data really is PCM, noise if it isn't;
     *  - `ai-<id>.wav`: the data decoded as Opus packets, when it has Opus structure.
     */
    private fun analyse(s: Session, sessionMs: Long): Map<String, Any?> {
        val dir = directory().apply { if (!exists()) mkdirs() }
        val base = "ai-${s.id}"
        val payloads = s.payloads.filter { it.isNotEmpty() }

        val sizes = payloads.groupingBy { it.size }.eachCount()
        val sizeText = sizes.entries.sortedByDescending { it.value }
            .joinToString(", ") { "${it.value}×${it.key} B" }

        // Opus check: every packet starts with a TOC byte, and a fixed encoder setup gives the
        // same TOC config (top 5 bits) in every packet. Random PCM bytes don't (≈1 in 32).
        val configs = payloads.groupingBy { (it[0].toInt() and 0xFF) shr 3 }.eachCount()
        val top = configs.maxByOrNull { it.value }
        val topConfig = top?.key ?: -1
        val consistency = if (payloads.isEmpty()) 0.0 else (top?.value ?: 0).toDouble() / payloads.size
        val opusLike = consistency >= 0.9 && (payloads.firstOrNull()?.get(0)?.toInt() ?: 0) != 0
        val opusMs = if (opusLike) payloads.sumOf { GlassesMediaUnpacker.opusPacketDurationUs(it) } / 1000 else 0L
        val pcmMs = s.payloadBytes / PCM_BYTES_PER_MS
        val pcmPlausible = sessionMs >= 1000 && pcmMs in (sessionMs * 6 / 10)..(sessionMs * 14 / 10)

        val raw = File(dir, "$base-payload.bin")
        val rawAsPcm = File(dir, "$base-raw-as-pcm16k.wav")
        val decoded = File(dir, "$base.wav")
        try {
            FileOutputStream(raw).use { out -> payloads.forEach { out.write(it) } }
            writePcmWav(raw, rawAsPcm)
        } catch (t: Throwable) {
            Log.e(TAG, "couldn't save the AI session data", t)
        }
        val decodedOk = opusLike && GlassesMediaUnpacker.opusPacketsToWav(payloads, decoded)

        val format = when {
            decodedOk -> "opus"
            opusLike -> "opusUndecoded"
            pcmPlausible -> "pcm16k"
            else -> "unknown"
        }
        val audio = when (format) {
            "opus" -> decoded
            "pcm16k" -> rawAsPcm
            else -> null
        }?.takeIf { it.exists() && it.length() > 44 }
        val audioMs = audio?.let { wavDurationMs(it) } ?: 0L
        val firstHex = payloads.firstOrNull()?.take(16)?.joinToString(" ") {
            String.format(Locale.US, "%02x", it.toInt() and 0xFF)
        } ?: ""

        val summary = buildString {
            append("${s.packets} packets, ${s.payloadBytes} data bytes ($sizeText), ")
            append("bad frames ${s.badFrames}, CRC errors ${s.crcErrors}; ")
            append("Opus TOC config $topConfig (${describeOpusConfig(topConfig)}) in ")
            append("${(consistency * 100).toInt()}% of packets; ")
            if (opusLike) append("Opus length ${opusMs} ms; ")
            append("as 16 kHz/16-bit/mono PCM it would last ${pcmMs} ms vs a ${sessionMs} ms session; ")
            append("format=$format")
            if (audio != null) append(", playable ${audio.name} (${audioMs} ms)")
            append("; first packet: $firstHex")
        }

        return mapOf(
            "sessionId" to s.id,
            "format" to format,
            "summary" to summary,
            "packetCount" to s.packets,
            "bytes" to s.payloadBytes,
            "sessionDurationMs" to sessionMs,
            "payloadSizes" to sizeText,
            "badFrames" to s.badFrames,
            "crcErrors" to s.crcErrors,
            "opusTocConfig" to topConfig,
            "opusTocConsistency" to consistency,
            "opusDurationMs" to opusMs,
            "pcmDurationMs" to pcmMs,
            "audioPath" to audio?.absolutePath,
            "audioDurationMs" to audioMs,
            "rawPath" to raw.takeIf { it.exists() }?.absolutePath,
            "rawAsPcmPath" to rawAsPcm.takeIf { it.exists() }?.absolutePath,
            "firstPacketHex" to firstHex,
        )
    }

    /** RFC 6716 §3.1 TOC config → mode, bandwidth and frame length. */
    private fun describeOpusConfig(config: Int): String {
        if (config !in 0..31) return "none"
        val (mode, bandwidth) = when {
            config < 4 -> "SILK" to "narrowband 8 kHz"
            config < 8 -> "SILK" to "mediumband 12 kHz"
            config < 12 -> "SILK" to "wideband 16 kHz"
            config < 14 -> "Hybrid" to "super-wideband"
            config < 16 -> "Hybrid" to "fullband"
            config < 20 -> "CELT" to "narrowband"
            config < 24 -> "CELT" to "wideband"
            config < 28 -> "CELT" to "super-wideband"
            else -> "CELT" to "fullband"
        }
        val frameMs = when {
            config < 12 -> listOf("10", "20", "40", "60")[config % 4]
            config < 16 -> listOf("10", "20")[config % 2]
            else -> listOf("2.5", "5", "10", "20")[config % 4]
        }
        return "$mode $bandwidth, $frameMs ms"
    }

    // ───────────────────────────── Files ─────────────────────────────

    private fun writePcmWav(pcm: File, out: File) {
        val dataLen = pcm.length().toInt()
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + dataLen); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(1)
            putInt(PCM_SAMPLE_RATE); putInt(PCM_SAMPLE_RATE * 2); putShort(2); putShort(16)
            put("data".toByteArray()); putInt(dataLen)
        }.array()
        FileOutputStream(out).use { o ->
            o.write(header)
            pcm.inputStream().use { it.copyTo(o) }
        }
    }

    private fun wavDurationMs(wav: File): Long = try {
        RandomAccessFile(wav, "r").use { f ->
            val head = ByteArray(44)
            f.readFully(head)
            val b = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN)
            val byteRate = b.getInt(28)
            if (byteRate <= 0) 0L else (wav.length() - 44) * 1000 / byteRate
        }
    } catch (_: Throwable) {
        0L
    }

    /** Keeps the newest [KEEP_SESSIONS] sessions' files. */
    private fun prune() {
        val files = directory().listFiles() ?: return
        fun idOf(f: File) = SESSION_FILE.find(f.name)?.groupValues?.get(1)?.toLongOrNull()
        val keep = files.mapNotNull { idOf(it) }.distinct().sortedDescending().take(KEEP_SESSIONS).toSet()
        files.forEach { f ->
            val id = idOf(f)
            if (id != null && id !in keep) f.delete()
        }
    }

    /** Same CRC the SDK puts in every frame header (CRC16/Modbus, see LargeDataHandler.addHeader). */
    private fun crc16(data: ByteArray): Int {
        var crc = 0xFFFF
        for (b in data) {
            crc = crc xor (b.toInt() and 0xFF)
            repeat(8) { crc = if ((crc and 1) != 0) (crc ushr 1) xor 0xA001 else crc ushr 1 }
        }
        return crc and 0xFFFF
    }
}
