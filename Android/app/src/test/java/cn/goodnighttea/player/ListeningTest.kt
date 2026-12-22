package cn.goodnighttea.player

import androidx.media3.common.Player
import org.junit.Assert.*
import org.junit.Test

class ListeningTest {
    @Test fun noisePresetRoundTripAndBounds() {
        val bed = Bed("pink", .25f, 2, 60)
        assertEquals(bed, Bed.decode(bed.encode()))
        assertNull(Bed.decode("../outside|0.1|2|30"))
        assertNull(Bed.decode("brown|NaN|2|10"))
        assertNull(Bed.decode("white|0.5|2|241"))
    }

    @Test fun longLoudBedPromptsAtBoundary() {
        assertTrue(Bed(level=.70f, minutes=30).warn)
        assertTrue(Bed(level=.80f, minutes=0).warn)
        assertFalse(Bed(level=.69f, minutes=30).warn)
        assertFalse(Bed(level=.70f, minutes=29).warn)
    }
    @Test fun manualOrderSurvivesReloadAndRemovals() {
        assertEquals(tracks, Order.Manual.apply(tracks.reversed(), listOf("missing","a","a")))
        assertEquals(tracks.reversed(), Order.Manual.apply(tracks, listOf("b","a")))
    }
    @Test fun bellBounds() {
        assertEquals(750, bellSeconds("", "12", "30"))
        assertEquals(86400, bellSeconds("24","",""))
        assertNull(bellSeconds("24","0","1"))
        assertNull(bellSeconds("", "", ""))
        assertNull(bellSeconds("","60","0"))
    }
    @Test fun threeValidDaysRequired() {
        val data = listOf(Day(400.0),Day(500.0),Day(0.0),Day(-1.0),Day())
        assertEquals(null to 2, baseline(data)[0])
        assertEquals(450.0 to 3, baseline(data + Day(450.0))[0])
    }
    @Test fun sleepBeforeExerciseBeforeActivity() {
        val today = Day(420.0, 9000.0, 900.0, 40.0)
        assertTrue(suggestion(today, List(7) { Day(480.0) }).startsWith("慢声"))
        assertTrue(suggestion(today, emptyList()).startsWith("身体"))
        assertTrue(suggestion(today.copy(workout = null), emptyList()).startsWith("自然"))
        assertTrue(suggestion(Day(hrv = 70.0), emptyList()).contains("通用"))
    }
    @Test fun personalThresholdAndSevenDayLimit() {
        val history = List(7) { Day(steps=4000.0) } + Day(steps=99999.0)
        assertTrue(suggestion(Day(steps=5000.0),history).startsWith("自然"))
        assertFalse(suggestion(Day(steps=4999.0),history).startsWith("自然"))
    }
    @Test fun stereoBeatFrequencies() {
        for (hz in listOf(2,6,10,16)) {
            val bytes = java.io.File("src/main/res/raw/beat$hz.wav").readBytes()
            val input = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            assertEquals(2,input.getShort(22).toInt())
            val start = bytes.size - RATE*4
            for (c in 0..1) {
                val crossings = (1 until RATE).count {
                    val index = start + it*4 + c*2
                    input.getShort(index-4) <= 0 && input.getShort(index) > 0
                }
                assertEquals(180 + (2*c-1)*hz/2,crossings)
            }
        }
    }
    @Test fun tagSearchAndExport() {
        val t = Track("a", "雨声/夜", "", 999, 1, tags = "ASMR", extension = "wav")
        assertTrue(t.matches("asmr"))
        assertEquals("雨声_夜.wav", t.exportName())
    }

    @Test fun readBundledStudioSounds() {
        for (name in listOf("hand_bell", "gel", "fire_bed", "fire_long", "rain_mix", "stream_mix", "birds_mix", "wind_mix", "gelorganic", "gelwetrub", "gelstickysqueeze", "gelstretch", "gelwetsquelch", "bell3loop", "bell7loop", "bell9loop", "bell11loop")) {
            val samples = monoWav(java.io.File("src/main/res/raw/$name.wav").readBytes())
            assertTrue(name, samples.size >= if (name == "bell3loop") RATE * 92 / 100 else RATE)
            assertTrue(samples.any { it.toInt() != 0 })
        }
    }

    @Test fun effectTimersAreIndependent() {
        val mix = Mix()
        mix.bell.until = Long.MAX_VALUE
        mix.bell.add(5, 1000)
        assertEquals(6000L, mix.bell.until)
        mix.bell.add(5, 4000)
        mix.gel.add(3, 5000)
        assertEquals(11000L, mix.bell.until)
        assertEquals(8000L, mix.gel.until)
        mix.gel.add(1, 9000)
        assertEquals(10000L, mix.gel.until)
    }

    @Test fun stereoRecordingHeader() {
        val header = java.nio.ByteBuffer.wrap(wavHeader(40, 2)).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        assertEquals(2, header.getShort(22).toInt())
        assertEquals(RATE * 4, header.getInt(28))
        assertEquals(4, header.getShort(32).toInt())
        assertEquals(40, header.getInt(40))
    }

    @Test fun wavRoundTrip() {
        val samples = monoWav(wavHeader(6) + byteArrayOf(0, 0, -1, 127, 0, -128))
        assertArrayEquals(shortArrayOf(0, 32767, -32768), samples)
    }

    @Test fun rejectTruncatedWav() {
        assertTrue(runCatching { monoWav(wavHeader(10) + byteArrayOf(0)) }.isFailure)
    }

    @Test fun noiseIsFiniteAndDistinct() {
        val signals = Noise.entries.map { kind ->
            val generator = Generator(kotlin.random.Random(42))
            List(RATE) { generator.sample(kind) }.also { signal ->
                assertTrue(signal.all { it.isFinite() })
                assertTrue(signal.any { it > 0.01f })
            }
        }
        assertEquals(3, signals.distinct().size)
    }
    private val first = Track("a", "Wind", "茶室", 60_000, 1)
    private val last = Track("b", "Rain", "古街", 120_000, 2)
    private val tracks = listOf(first, last)

    @Test fun searchTitleAndArtist() {
        assertTrue(first.matches(" wind "))
        assertTrue(last.matches("古街"))
        assertFalse(last.matches("Wind"))
    }

    @Test fun sortUsesMetadata() {
        for (order in listOf(Order.Title, Order.Newest, Order.Long))
            assertEquals(tracks.reversed(), order.apply(tracks))
        for (order in listOf(Order.Reverse, Order.Oldest, Order.Short))
            assertEquals(tracks, order.apply(tracks.reversed()))
    }

    @Test fun sleepAtEndOverridesAllModes() {
        for (mode in Mode.entries) {
            val plan = playbackPlan(mode, true)
            assertEquals(Player.REPEAT_MODE_OFF, plan.repeat)
            assertTrue(plan.pauseAtEnd)
        }
    }

    @Test fun singlePlayAndSequenceHaveDifferentBoundaries() {
        assertTrue(playbackPlan(Mode.Once, false).pauseAtEnd)
        assertFalse(playbackPlan(Mode.Sequence, false).pauseAtEnd)
        assertEquals(Player.REPEAT_MODE_ONE, playbackPlan(Mode.Repeat, false).repeat)
    }

    @Test fun shuffleAndListLoop() {
        assertTrue(playbackPlan(Mode.Shuffle, false).shuffle)
        assertFalse(playbackPlan(Mode.Loop, false).shuffle)
        assertEquals(Player.REPEAT_MODE_ALL, playbackPlan(Mode.Loop, false).repeat)
    }

    @Test fun customSleepTimerBounds() {
        assertEquals(60_000L, timerDelay(1))
        assertEquals(14_400_000L, timerDelay(240))
        for (bad in listOf(-1, 0, 241, Int.MAX_VALUE)) assertEquals(0L, timerDelay(bad))
    }
}
