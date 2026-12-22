package cn.goodnighttea.player

import android.app.Application
import android.content.*
import android.net.Uri
import android.os.Bundle
import android.os.IBinder
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private val model by viewModels<ListeningModel>()
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { TeaApp(model) }
    }

    override fun onStop() {
        if (!isChangingConfigurations) {
            model.service?.stopProps()
            model.service?.run { if (!player.isPlaying) ambience.pause() }
        }
        super.onStop()
    }
}

class ListeningModel(private val app: Application) : AndroidViewModel(app), ServiceConnection {
    private val prefs = app.getSharedPreferences("listening", Context.MODE_PRIVATE)
    private val library = Library(app)
    var theme by mutableIntStateOf(prefs.getInt("theme", 0))
        private set
    fun appearance(index: Int) {
        theme = index
        prefs.edit().putInt("theme", index).apply()
    }
    private fun ordered(data: List<Track>) =
        order.apply(data, prefs.getString("queue", "")!!.split(','))
    fun reorder(data: List<Track>) {
        if (busy || data.map { it.id }.toSet() != tracks.map { it.id }.toSet()) return
        prefs.edit().putString("queue", data.joinToString(",") { it.id }).apply()
        sort(Order.Manual)
    }
    var keepScreen by mutableStateOf(prefs.getBoolean("keep", false))
    var accepted by mutableStateOf(prefs.getBoolean("welcome", false))
        private set
    var order by mutableStateOf(Order.entries.getOrElse(prefs.getInt("order", 0)) { Order.Newest })
        private set
    var tracks by mutableStateOf(emptyList<Track>())
        private set
    var missing by mutableStateOf(emptySet<String>())
        private set
    var service by mutableStateOf<PlaybackService?>(null)
        private set
    var busy by mutableStateOf(false)
        private set
    var message by mutableStateOf<String?>(null)
    private var bound = false
    private var loaded = false

    init { if (accepted) start() }

    fun accept() {
        prefs.edit().putBoolean("welcome", true).apply()
        accepted = true
        if (!bound) start()
    }

    fun showWelcome() {
        service?.run { player.pause(); stopBed(); stopProps(); timer(0) }
        prefs.edit().putBoolean("welcome",false).apply()
        accepted = false
    }

    private fun start() {
        val intent = Intent(app, PlaybackService::class.java).setAction("tea.local")
        bound = app.bindService(intent, this, Context.BIND_AUTO_CREATE)
        if (!bound) message = "播放器启动失败，请重新打开应用。"
        update {}
    }

    override fun onServiceConnected(name: ComponentName, binder: IBinder) {
        service = (binder as PlaybackService.Local).service
        sync()
    }
    override fun onServiceDisconnected(name: ComponentName) { service = null }
    override fun onCleared() {
        if (bound) app.unbindService(this)
    }

    private fun sync() {
        if (loaded) service?.updateQueue(tracks.filterNot { it.id in missing }, library)
    }

    private fun update(success: () -> Unit = {}, operation: () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                val (all, lost) = withContext(Dispatchers.IO) {
                    operation()
                    val data = library.load()
                    data to data.filterNot { library.file(it.id).isFile }.map { it.id }.toSet()
                }
                missing = lost
                tracks = ordered(all)
                loaded = true
                sync()
                success()
            } catch (e: Exception) {
                message = "资料库更新失败，请检查可用空间。"
            } finally {
                busy = false
            }
        }
    }

    fun importFiles(uris: List<Uri>) {
        if (uris.isEmpty()) return
        update {
            var added = 0
            var failed = 0
            for (uri in uris) {
                try {
                    if (library.import(uri) != null) added++
                } catch (e: Exception) { failed++ }
            }
            val result = "新增 $added 首，重复 ${uris.size - added - failed} 首，失败 $failed 首"
            viewModelScope.launch { message = result }
        }
    }

    fun favorite(track: Track) = update { library.save(track.copy(favorite = !track.favorite)) }

    fun edit(track: Track, image: Uri?, previous: String) = update { library.edit(track, image, previous) }

    fun remove(track: Track) {
        service?.player?.let { if (it.currentMediaItem?.mediaId == track.id) it.pause() }
        update { library.delete(track) }
    }

    fun export(track: Track, uri: Uri) = update({ message = "已导出音频副本" }) {
        library.file(track.id).inputStream().use { input ->
            requireNotNull(app.contentResolver.openOutputStream(uri, "wt")).use { input.copyTo(it) }
        }
    }

    fun record(file: java.io.File, title: String, done: () -> Unit) = update({
        file.delete()
        message = "录音已保存到资料库"
        done()
    }) {
        val source = if (file.extension == "wav") encodeStudio(file) else file
        try { library.import(Uri.fromFile(source), title) }
        finally { if (source != file) source.delete() }
    }

    fun sort(next: Order) {
        order = next
        prefs.edit().putInt("order", next.ordinal).apply()
        tracks = ordered(tracks)
        sync()
    }
}
