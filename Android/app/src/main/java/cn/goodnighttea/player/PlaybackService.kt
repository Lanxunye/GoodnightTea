package cn.goodnighttea.player

import android.app.PendingIntent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import android.content.Intent
import android.net.Uri
import android.os.Binder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

enum class Mode(val label: String) {
    Sequence("顺序播放"), Loop("列表循环"), Repeat("单曲循环"), Shuffle("随机播放"), Once("单曲播放")
}

data class PlaybackPlan(val repeat: Int, val shuffle: Boolean, val pauseAtEnd: Boolean)

fun timerDelay(minutes: Int) = if (minutes in 1..240) minutes * 60_000L else 0L

fun playbackPlan(mode: Mode, sleepAtEnd: Boolean) = PlaybackPlan(
    repeat = when {
        sleepAtEnd -> Player.REPEAT_MODE_OFF
        mode == Mode.Repeat -> Player.REPEAT_MODE_ONE
        mode == Mode.Loop || mode == Mode.Shuffle -> Player.REPEAT_MODE_ALL
        else -> Player.REPEAT_MODE_OFF
    },
    shuffle = mode == Mode.Shuffle,
    pauseAtEnd = sleepAtEnd || mode == Mode.Once
)

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class PlaybackService : MediaSessionService() {
    val bell by lazy { Loop(this) }
    val beat by lazy { Loop(this) }
    val fire by lazy { Loop(this) }
    var preset by androidx.compose.runtime.mutableIntStateOf(0)
    var beatTime by androidx.compose.runtime.mutableIntStateOf(0)
    fun stopProps() { bell.stop(); beat.stop(); fire.stop() }
    inner class Local : Binder() { val service get() = this@PlaybackService }
    private val handler = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("listening", MODE_PRIVATE) }
    lateinit var player: ExoPlayer
        private set
    lateinit var ambience: ExoPlayer
        private set
    private lateinit var session: MediaSession
    var mode = Mode.Sequence
        private set
    var sleepAtEnd = false
        private set
    var deadline = 0L
        private set
    var noiseDeadline = 0L
        private set
    private val sleep = Runnable { player.pause(); timer(0) }
    var bed by androidx.compose.runtime.mutableStateOf(Bed())
        private set
    private val fadeSeconds get() = bed.fade
    private val noiseLevel get() = bed.level
    private var fade: Runnable? = null
    private val stopNoise = Runnable { ramp(false); noiseTimer(0) }
    private fun ramp(up: Boolean) {
        fade?.let { handler.removeCallbacks(it) }
        val from = if (up) 0f else ambience.volume
        val start = SystemClock.uptimeMillis()
        val duration = fadeSeconds * 1000L
        val task = object : Runnable {
            override fun run() {
                val t = if (duration == 0L) 1f else ((SystemClock.uptimeMillis()-start).toFloat()/duration).coerceIn(0f,1f)
                ambience.volume = if (up) noiseLevel*t else from*(1f-t)
                if (t < 1f) handler.postDelayed(this, 40)
                else if (!up) ambience.pause()
            }
        }
        fade = task
        task.run()
    }

    override fun onCreate() {
        super.onCreate()
        player = ExoPlayer.Builder(this)
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
        ambience = ExoPlayer.Builder(this).setHandleAudioBecomingNoisy(true).build().apply {
            repeatMode = Player.REPEAT_MODE_ONE
            volume = 0.20f
        }
        mode = Mode.entries.getOrElse(prefs.getInt("mode", 0)) { Mode.Sequence }
        applyPlan()
        player.setPlaybackSpeed(prefs.getFloat("speed", 1f))
        player.addListener(object : Player.Listener {
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                mediaItem?.let { prefs.edit().putString("current", it.mediaId).apply() }
            }
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (!playWhenReady && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM && sleepAtEnd) {
                    timer(0)
                }
            }
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED && sleepAtEnd) timer(0)
            }
            override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
                if (playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE) ambience.pause()
            }
        })
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaSession.Builder(this, player).setSessionActivity(open).build()
        addSession(session)
    }

    override fun onBind(intent: Intent?): IBinder? =
        if (intent?.action == "tea.local") Local() else super.onBind(intent)

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    fun updateQueue(tracks: List<Track>, library: Library) {
        if (player.mediaItemCount == tracks.size && tracks.indices.all {
            val item = player.getMediaItemAt(it)
            item.mediaId == tracks[it].id && item.mediaMetadata.title == tracks[it].title &&
                item.mediaMetadata.artist == tracks[it].author
        }) return
        val id = player.currentMediaItem?.mediaId ?: prefs.getString("current", null)
        val old = (0 until player.mediaItemCount).map { player.getMediaItemAt(it) }.toMutableList()
        if (old.size == tracks.size && old.associate { it.mediaId to (it.mediaMetadata.title to it.mediaMetadata.artist) } ==
            tracks.associate { it.id to (it.title to it.author) }) {
            tracks.forEachIndexed { i, track ->
                if (old[i].mediaId != track.id) {
                    val from = old.indexOfFirst { it.mediaId == track.id }
                    old.add(i, old.removeAt(from))
                    player.moveMediaItem(from, i)
                }
            }
            return
        }
        val index = tracks.indexOfFirst { it.id == id }
        val position = if (index >= 0) player.currentPosition else 0L
        if (index < 0) player.pause()
        if (tracks.isEmpty()) {
            player.clearMediaItems()
            return
        }
        val items = tracks.map { track ->
            MediaItem.Builder().setMediaId(track.id).setUri(Uri.fromFile(library.file(track.id)))
                .setMediaMetadata(MediaMetadata.Builder().setTitle(track.title).setArtist(track.author).build())
                .build()
        }
        player.setMediaItems(items, index.coerceAtLeast(0), position)
        player.prepare()
    }

    fun chooseMode(value: Mode) {
        mode = value
        prefs.edit().putInt("mode", mode.ordinal).apply()
        applyPlan()
    }

    private fun applyPlan() {
        val plan = playbackPlan(mode, sleepAtEnd)
        player.repeatMode = plan.repeat
        player.shuffleModeEnabled = plan.shuffle
        player.pauseAtEndOfMediaItems = plan.pauseAtEnd
    }

    fun speed(value: Float) {
        player.setPlaybackSpeed(value)
        prefs.edit().putFloat("speed", value).apply()
    }

    fun timer(minutes: Int) {
        handler.removeCallbacks(sleep)
        sleepAtEnd = minutes == -1
        applyPlan()
        deadline = schedule(minutes, sleep)
    }

    fun noiseTimer(minutes: Int) {
        handler.removeCallbacks(stopNoise)
        noiseDeadline = schedule(minutes, stopNoise)
    }

    private fun schedule(minutes: Int, action: Runnable): Long {
        val delay = timerDelay(minutes)
        if (delay == 0L) return 0L
        handler.postDelayed(action, delay)
        return SystemClock.uptimeMillis() + delay
    }

    fun pauseBed() {
        noiseTimer(0)
        ramp(false)
    }

    fun stopBed() {
        fade?.let { handler.removeCallbacks(it) }
        noiseTimer(0)
        ambience.pause()
        ambience.seekTo(0)
    }

    fun applyBed(next: Bed, start: Boolean) {
        val old = bed
        bed = next
        if (!start) return
        val uri = builtInSounds[next.source]?.let { Uri.parse("android.resource://$packageName/$it") }
            ?: Uri.fromFile(java.io.File(filesDir, next.source))
        val change = ambience.currentMediaItem?.localConfiguration?.uri != uri || ambience.playerError != null
        if (!ambience.playWhenReady || old.minutes != next.minutes || ambience.playerError != null)
            noiseTimer(next.minutes)
        if (change) {
            ambience.setMediaItem(MediaItem.fromUri(uri))
            ambience.prepare()
        }
        if (change || !ambience.playWhenReady) ramp(true) else ambience.volume = next.level
        ambience.play()
    }

    fun playIndex(index: Int) {
        if (index !in 0 until player.mediaItemCount) return
        player.seekToDefaultPosition(index)
        if (player.playbackState == Player.STATE_IDLE) player.prepare()
        player.play()
    }

    override fun onDestroy() {
        stopProps()
        handler.removeCallbacksAndMessages(null)
        session.release()
        player.release()
        ambience.release()
        super.onDestroy()
    }
}
