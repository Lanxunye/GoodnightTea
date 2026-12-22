package cn.goodnighttea.player

import android.media.*
import java.io.File

// Studio PCM has a fixed 44-byte header. Drain the encoder before closing the container.
fun encodeStudio(wav: File): File {
    val result = File.createTempFile("tea", ".m4a", wav.parentFile)
    try {
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        try {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, RATE, 2)
            format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            format.setInteger(MediaFormat.KEY_BIT_RATE, 160000)
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val mux = MediaMuxer(result.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            try {
                wav.inputStream().buffered().use { input ->
                    check(input.skip(44) == 44L)
                    val info = MediaCodec.BufferInfo()
                    val block = ByteArray(2048)
                    var samples = 0L
                    var eof = false
                    var track = -1
                    var stalls = 0
                    while (true) {
                        check(stalls++ < 500)
                        if (!eof) {
                            val i = codec.dequeueInputBuffer(10000)
                            if (i >= 0) {
                                val count = input.read(block)
                                eof = count < 0
                                if (!eof) requireNotNull(codec.getInputBuffer(i)).put(block,0,count)
                                codec.queueInputBuffer(i,0,count.coerceAtLeast(0),samples * 1000000L / RATE,
                                    if (eof) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                                if (!eof) samples += count / 4
                                stalls = 0
                            }
                        }
                        val i = codec.dequeueOutputBuffer(info, if (eof) 10000 else 0)
                        if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            track = mux.addTrack(codec.outputFormat)
                            mux.start()
                        } else if (i >= 0) {
                            stalls = 0
                            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0)
                                mux.writeSampleData(track, requireNotNull(codec.getOutputBuffer(i)), info)
                            codec.releaseOutputBuffer(i,false)
                            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                        }
                    }
                }
                mux.stop()
            } finally { mux.release() }
        } finally { codec.release() }
        return result
    } catch (e: Exception) {
        result.delete()
        throw e
    }
}
