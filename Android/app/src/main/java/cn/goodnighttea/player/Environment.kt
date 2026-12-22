package cn.goodnighttea.player

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*

data class Bed(val source: String = "white", val level: Float = .2f, val fade: Int = 2, val minutes: Int = 0) {
    val warn get() = level >= .70f && (minutes == 0 || minutes >= 30)
    fun encode() = "$source|$level|$fade|$minutes"
    companion object {
        fun decode(text: String): Bed? = runCatching {
            val parts = text.split('|')
            require(parts.size == 4)
            val b = Bed(parts[0],parts[1].toFloat(),parts[2].toInt(),parts[3].toInt())
            require(b.level in 0f..1f && b.fade in listOf(0,1,2,5) && b.minutes in 0..240)
            require(b.source in builtInSounds || b.source.matches(Regex("[a-f0-9-]{36}")))
            b
        }.getOrNull()
    }
}

val builtInSounds = mapOf("rain" to R.raw.rain,"stream" to R.raw.stream,"birds" to R.raw.birds,"wind" to R.raw.wind,"white" to R.raw.noise, "pink" to R.raw.pink, "brown" to R.raw.brown)
private val defaults = mapOf("柔和粉噪" to Bed("pink"), "低沉棕噪" to Bed("brown",.18f),
    "纯净白噪" to Bed("white",.16f))

private fun copySound(context: Context, uri: Uri): String {
    val id = UUID.randomUUID().toString()
    val file = File(context.filesDir, id)
    try {
        requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.path)
            require(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
        } finally { retriever.release() }
        return id
    } catch (e: Exception) {
        file.delete()
        throw e
    }
}

@Composable
fun Environment(service: PlaybackService, model: ListeningModel) {
    val context = LocalContext.current.applicationContext
    val prefs = remember { context.getSharedPreferences("environment",0) }
    var entries by remember { mutableStateOf(prefs.all.toMap()) }
    val names = linkedMapOf("rain" to "雨声","stream" to "溪水","birds" to "鸟鸣","wind" to "风声","white" to "白噪音", "pink" to "粉红噪音", "brown" to "棕噪音")
    val presets = defaults.toMutableMap()
    for ((key, value) in entries) {
        if (key.startsWith("file:")) names[key.drop(5)] = value.toString().substringBefore('\n')
        if (key.startsWith("preset:")) Bed.decode(value.toString())?.let { presets[key.drop(7)] = it }
    }
    var pending by remember { mutableStateOf<Bed?>(null) }
    val bed = service.bed
    val audio = service.ambience
    val now = clockTick()
    val playing = audio.playWhenReady && audio.playerError == null
    fun apply(next: Bed, start: Boolean = playing) {
        if (next.warn && start) pending = next else service.applyBed(next, start)
    }
    if (pending != null) {
        val value = pending!!
        fun lower() { service.applyBed(value.copy(level=.2f),true); pending = null }
        AlertDialog(onDismissRequest = { pending = null }, title = { Text("确认环境声音量") },
            text = { Text("计划以较高音量持续播放 30 分钟以上或不定时。可以先调低到 20%。") },
            confirmButton = { Button(::lower) { Text("降低音量") } },
            dismissButton = { TextButton({ service.applyBed(value,true); pending = null }) { Text("继续") } })
    }
    var name by rememberSaveable { mutableStateOf("") }
    var title by rememberSaveable { mutableStateOf("") }
    var license by rememberSaveable { mutableStateOf("") }
    var author by rememberSaveable { mutableStateOf("") }
    var importing by remember { mutableStateOf(false) }
    var expand by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            importing = true
            val info = listOf(title,license,author).joinToString("\n") { it.trim().replace('\n',' ') }
            try {
                val id = withContext(Dispatchers.IO) {
                    val id = copySound(context, uri)
                    prefs.edit().putString("file:$id",info).apply()
                    id
                }
                entries = prefs.all.toMap()
                apply(service.bed.copy(source=id),audio.playWhenReady)
                title=""; license=""; author=""; expand=false
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { model.message = "导入失败，请检查格式和存储空间" }
            finally { importing=false }
        }
    }
    Sheet("环境声") {
        Text("独立音量与定时，可叠加主音声。单独播放时请保持前台。")
        names.keys.take(7).chunked(4).forEach { row ->
            Segments(row.map { names.getValue(it) }, row.indexOf(bed.source)) { apply(bed.copy(source=row[it])) }
        }
        val custom = names.keys.drop(7)
        if (custom.isNotEmpty()) Choices(custom.map { names.getValue(it) },custom.indexOf(bed.source)) { apply(bed.copy(source=custom[it])) }
        var credits by remember { mutableStateOf(false) }
        if (bed.source in names.keys.take(4)) TextButton({ credits = true }) { Text("自然声来源 · CC0") }
        if (credits) AlertDialog(onDismissRequest={ credits=false }, title={ Text("自然声来源") },
            text={ Text(remember { context.resources.openRawResource(R.raw.nature_credits).bufferedReader().use { it.readText() } },
                Modifier.verticalScroll(rememberScrollState())) }, confirmButton={ TextButton({ credits=false }) { Text("完成") } })
        entries["file:${bed.source}"]?.let { Text(it.toString().replace("\n"," · ")) }
        Row(verticalAlignment=Alignment.CenterVertically) {
            Button({ if (playing) service.pauseBed() else apply(bed,true) }) { Text(if (playing) "暂停" else "播放") }
            TextButton({ service.stopBed() }) { Text("停止") }
            Timer(if (service.noiseDeadline > 0) time(service.noiseDeadline-now)
                else if (bed.minutes > 0) "${bed.minutes} 分钟" else "定时",false) { apply(bed.copy(minutes=it)) }
        }
        Text("音量 ${(bed.level*100).toInt()}%")
        Slider(bed.level, { if (pending == null) apply(bed.copy(level=it)) })
        Text("淡入淡出")
        val fades = listOf(0,1,2,5)
        Choices(fades.map { "$it 秒" }, fades.indexOf(bed.fade)) { apply(bed.copy(fade=fades[it])) }
        Text("常用预设", style=MaterialTheme.typography.titleSmall)
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            presets.forEach { (label,preset) -> TextButton({ apply(preset) }) { Text(label) } }
        }
        Row(verticalAlignment=Alignment.CenterVertically) {
            OutlinedTextField(name,{ name=it.take(24) },Modifier.weight(1f),singleLine=true,label={ Text("新预设名称") })
            TextButton({
                prefs.edit().putString("preset:"+name.trim(), bed.encode()).apply()
                entries=prefs.all.toMap(); name=""
            }, enabled=name.isNotBlank() && name.trim() !in presets) { Text("保存") }
        }
        TextButton({ expand = !expand }) { Text(if (expand) "收起" else "导入自己的环境声") }
        if (expand) {
            OutlinedTextField(title,{ title=it.take(64) },singleLine=true,label={ Text("声音名称") })
            OutlinedTextField(license,{ license=it.take(100) },singleLine=true,label={ Text("许可证或使用授权") })
            OutlinedTextField(author,{ author=it.take(120) },singleLine=true,label={ Text("作者或来源") })
            Button({ picker.launch(arrayOf("audio/*")) },enabled=!importing && listOf(title,license,author).all { it.isNotBlank() }) {
                Text(if (importing) "导入中…" else "选择本地音频")
            }
        }
        if (audio.playerError != null) Text("无法播放所选环境声，请更换文件。")
    }
}
