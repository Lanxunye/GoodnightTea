package cn.goodnighttea.player

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.SystemClock
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.*
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch
import java.io.File

class StudioState(private val app: Application) : AndroidViewModel(app) {
    var open by mutableStateOf(false)
    var mic by mutableStateOf(false)
    var recording by mutableStateOf(false)
    var stopping by mutableStateOf(false)
    var draft by mutableStateOf<File?>(null)
    var error by mutableStateOf("")
    var previewing by mutableStateOf(false)
    var started by mutableLongStateOf(0)
    var mix by mutableStateOf(Mix())
    private var recorder: MediaRecorder? = null
    private var player: MediaPlayer? = null
    private var pending: File? = null

    @Suppress("DEPRECATION")
    fun start(service: PlaybackService) {
        if (!open || recording || draft != null) return
        service.player.pause()
        service.stopProps()
        service.stopBed()
        error = ""
        try {
            val file = File.createTempFile("studio", if (mic) ".m4a" else ".wav", app.cacheDir)
            pending = file
            started = SystemClock.uptimeMillis()
            if (mic) {
                val r = MediaRecorder()
                recorder = r
                r.setAudioSource(MediaRecorder.AudioSource.MIC)
                r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                r.setAudioSamplingRate(RATE)
                r.setAudioEncodingBitRate(128000)
                r.setOutputFile(file.absolutePath)
                r.setMaxDuration(1800000)
                r.setOnInfoListener { source, code, _ ->
                    if (source === recorder && code == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED)
                        finishMic(file.length() > 0)
                }
                r.setOnErrorListener { source, _, _ -> if (source === recorder) finishMic(false) }
                r.prepare()
                r.start()
                recording = true
            } else {
                mix.reset()
                recording = true
                viewModelScope.launch {
                    try {
                        mix.write(app, file)
                        draft = file
                    } catch (e: Exception) {
                        file.delete()
                        error = if (e.message?.startsWith("录音没有") == true) e.message!! else "内录失败，请检查存储空间。"
                    } finally {
                        pending = null
                        recording = false
                        stopping = false
                    }
                }
            }
        } catch (e: Exception) {
            finishMic(false)
            error = "无法启动录音，请检查权限、可用空间及麦克风占用情况。"
        }
    }

    private fun finishMic(success: Boolean) {
        recorder?.release()
        recorder = null
        if (success) draft = pending else {
            pending?.delete()
            error = "录音未完成，请重新录制。"
        }
        pending = null
        recording = false
    }

    fun stop() {
        stopPreview()
        if (!recording) return
        if (mic) finishMic(runCatching { requireNotNull(recorder).stop() }.isSuccess)
        else { stopping = true; mix.running = false }
    }

    fun stopPreview() {
        player?.release()
        player = null
        previewing = false
    }

    fun preview() {
        if (previewing) return stopPreview()
        try {
            val p = MediaPlayer()
            player = p
            p.setDataSource(requireNotNull(draft).absolutePath)
            p.setOnCompletionListener { stopPreview() }
            p.setOnErrorListener { _, _, _ -> stopPreview(); error = "试听失败"; true }
            p.prepare()
            p.start()
            previewing = true
        } catch (e: Exception) {
            stopPreview()
            error = "试听失败，请重新录制。"
        }
    }

    fun discard() {
        stopPreview()
        draft?.delete()
        draft = null
        error = ""
    }

    override fun onCleared() {
        stop()
        discard()
    }
}

@Composable
fun Studio(model: ListeningModel, service: PlaybackService, state: StudioState = viewModel(), onSave: () -> Unit, silence: () -> Unit) {
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it && lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) state.start(service)
        else state.error = "未启动麦克风，可选择茶间内录。"
    }
    Button({ silence(); service.stopProps(); state.open = true }, enabled = !model.busy) { Text("录制声轨") }
    if (!state.open) return
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { state.stop() }
    DisposableEffect(state) { onDispose { state.stop() } }
    var confirm by remember { mutableStateOf(false) }
    var title by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf("茶间录音") }
    val close = {
        if (!model.busy) {
            state.stop()
            if (state.draft != null || state.recording) confirm = true
            else state.open = false
        }
    }
    StudioSheet(close, body = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val now = clockTick()
            val file = state.draft
            if (file != null) {
                Text("录音已停止，保存后可在资料库导出。")
                OutlinedTextField(title, { title = it.take(80) }, label = { Text("声轨名称") }, singleLine = true)
                TextButton(state::preview, enabled = !model.busy) { Text(if (state.previewing) "停止试听" else "试听") }
                TextButton({ confirm = true }, enabled = !model.busy) { Text("放弃这段录音") }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(!state.mic, { state.mic = false }, label = { Text("茶间内录") }, enabled = !state.recording)
                    FilterChip(state.mic, { state.mic = true }, label = { Text("麦克风") }, enabled = !state.recording)
                }
                Text("最长 30 分钟，离开前台自动停止。")
                if (state.mic) Text("收录周围声音，保存为 M4A。") else {
                    Mixer(state,now)
                }
            }
            if (state.error.isNotEmpty()) Text(state.error, color = MaterialTheme.colorScheme.error)
        }
    }, actions = {
        val file = state.draft
        if (file != null) Button({
            state.stopPreview()
            model.record(file, title.trim()) { state.draft = null; state.open = false; onSave() }
        }, enabled = !model.busy && title.isNotBlank()) { Text("保存到资料库") }
        else if (state.recording) Button(state::stop, enabled = !state.stopping) { Text("停止录音") }
        else Button({
            if (state.mic && state.getApplication<Application>().checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) permission.launch(Manifest.permission.RECORD_AUDIO)
            else state.start(service)
        }) { Text("开始录音") }
    }, busy = model.busy || state.recording, state = state)
    if (confirm && !state.recording) AlertDialog(onDismissRequest = { confirm = false },
        title = { Text("放弃未保存的录音？") },
        confirmButton = { TextButton({ state.discard(); confirm = false; state.open = false }) { Text("放弃") } },
        dismissButton = { TextButton({ confirm = false }) { Text("保留") } })
}
