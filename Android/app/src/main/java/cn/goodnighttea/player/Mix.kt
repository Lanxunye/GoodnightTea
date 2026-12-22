package cn.goodnighttea.player

import android.content.Context
import android.media.*
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.*
import kotlin.random.Random

const val RATE = 44100

fun wavHeader(bytes: Int, channels: Int = 1): ByteArray = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
    .put("RIFF".encodeToByteArray()).putInt(36 + bytes).put("WAVEfmt ".encodeToByteArray())
    .putInt(16).putShort(1).putShort(channels.toShort()).putInt(RATE).putInt(RATE * 2 * channels)
    .putShort((channels * 2).toShort()).putShort(16).put("data".encodeToByteArray()).putInt(bytes).array()

fun monoWav(data: ByteArray): ShortArray {
    val input = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
    require(input.getInt(24) == RATE && input.getShort(34).toInt() == 16)
    val channels = input.getShort(22).toInt()
    require(channels in 1..2)
    input.position(12)
    while (input.remaining() >= 8) {
        val kind = input.int
        val length = input.int
        require(length in 0..input.remaining())
        if (kind == 0x61746164) return ShortArray(length / (channels * 2)) {
            val left = input.short
            if (channels == 1) left else ((left + input.short) / 2).toShort()
        }
        input.position(input.position() + length + length % 2)
    }
    error("音效格式异常")
}

class Effect {
    @Volatile var until = 0L
    @Volatile var tone = 0
    fun add(seconds: Int, now: Long) {
        require(seconds in 1..86400)
        until = maxOf(now, if (until == Long.MAX_VALUE) 0 else until) + seconds * 1000L
    }
}

class Mix {
    val bell = Effect()
    val gel = Effect()
    var nature = 0
    var flame = 0
    fun reset() {
        bell.until = 0
        gel.until = 0
        taps.clear()
        running = true
    }
    @Volatile var noise = .2f
    @Volatile var fire = .2f
    @Volatile var running = true
    @Volatile var ready = false
    private val taps = ConcurrentLinkedQueue<Int>()
    fun tap(id: Int) { if (ready) taps.add(id) }

    suspend fun write(context: Context, target: File) = withContext(Dispatchers.IO) {
        fun load(id: Int) = context.resources.openRawResource(id).use { monoWav(it.readBytes()) }
        val bed = load(if (flame == 0) R.raw.fire_bed else R.raw.fire_long)
        val base = listOf(R.raw.rain_mix,R.raw.stream_mix,R.raw.birds_mix,R.raw.wind_mix).get(nature).let(::load)
        val sounds = (bellSingles + bellLoops + gels).associateWith { load(it) }
        var bellPos = 0
        var gelPos = 0
        val active = mutableListOf<Pair<ShortArray, Int>>()
        val output = AudioTrack.Builder().setAudioFormat(AudioFormat.Builder()
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).setSampleRate(RATE)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
            .setBufferSizeInBytes(maxOf(8192, AudioTrack.getMinBufferSize(RATE,
                AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT))).build()
        try {
            RandomAccessFile(target, "rw").use { file ->
                file.write(wavHeader(0,2))
                output.play()
                ready = true
                val bytes = ByteArray(4096)
                val pcm = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                var frame = 0
                var audible = false
                while (running && frame < RATE * 1800) {
                    ensureActive()
                    while (true) {
                        val sound = sounds[taps.poll() ?: break] ?: continue
                        if (active.size >= 8) active.removeAt(0)
                        active.add(sound to 0)
                    }
                    pcm.clear()
                    val now = android.os.SystemClock.elapsedRealtime()
                    val ring = if (bell.until > now) sounds[bellLoops[bell.tone]] else null
                    val rub = if (gel.until > now) sounds[gels[gel.tone]] else null
                    if (ring == null) bellPos = 0
                    if (rub == null) gelPos = 0
                    repeat(bytes.size / 4) { i ->
                        var value = bed[frame % bed.size] * fire + base[frame % base.size].toFloat() * noise
                        if (ring != null) value += ring[bellPos++ % ring.size] * .4f
                        if (rub != null) value += rub[gelPos++ % rub.size] * .35f
                        for ((sound, offset) in active) {
                            if (offset + i < sound.size) value += sound[offset + i] * .4f
                        }
                        for (side in -1..1 step 2) {
                            val sample = value.toInt().coerceIn(-32768,32767)
                            if (sample != 0) audible = true
                            pcm.putShort(sample.toShort())
                        }
                        frame++
                    }
                    for (i in active.indices.reversed()) {
                        val (sound, offset) = active[i]
                        val next = offset + bytes.size / 4
                        if (next >= sound.size) active.removeAt(i) else active[i] = sound to next
                    }
                    check(output.write(bytes, 0, bytes.size) == bytes.size)
                    file.write(bytes)
                }
                check(audible) { "录音没有声音，请调高底声或点按音效。" }
                file.seek(0)
                file.write(wavHeader(frame * 4,2))
            }
        } finally {
            ready = false
            output.release()
        }
    }
}
