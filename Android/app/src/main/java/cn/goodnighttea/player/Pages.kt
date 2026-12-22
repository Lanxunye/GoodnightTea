package cn.goodnighttea.player

import android.media.AudioAttributes
import android.media.SoundPool
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle

@Composable
fun Collection(model: ListeningModel, service: PlaybackService, pick: () -> Unit, open: () -> Unit) {
    var search by rememberSaveable { mutableStateOf("") }
    var favorites by rememberSaveable { mutableStateOf(false) }
    var lostOnly by rememberSaveable { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    OutlinedTextField(search, { search = it }, Modifier.fillMaxWidth(), singleLine = true,
        leadingIcon = { Icon(Icons.Default.Search, null) }, placeholder = { Text("搜索标题、作者或标签") })
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically) {
        FilterChip(favorites, { favorites = !favorites }, label = { Text("收藏") })
        FilterChip(lostOnly, { lostOnly = !lostOnly }, label = { Text("缺失") })
        Box {
            TextButton({ menu = true }) { Text(model.order.label); Icon(Icons.Default.ArrowDropDown, null) }
            DropdownMenu(menu, { menu = false }) {
                Order.entries.forEach { order ->
                    DropdownMenuItem({ Text(order.label) }, { model.sort(order); menu = false })
                }
            }
        }
    }
    val tracks = model.tracks.filter { it.matches(search) && (!favorites || it.favorite) && (!lostOnly || it.id in model.missing) }
    if (tracks.isEmpty()) {
        if (model.tracks.isEmpty()) Button(pick, enabled = !model.busy) { Text("导入音声") }
        else Text("没有符合条件的音声")
    }
    LazyColumn {
        items(tracks, key = { it.id }) { track ->
            val missing = track.id in model.missing
            ListItem(modifier = Modifier.clickable {
                if (missing) pick() else {
                    val player = service.player
                    val index = (0 until player.mediaItemCount).firstOrNull { player.getMediaItemAt(it).mediaId == track.id }
                    if (index != null) { service.playIndex(index); open() }
                }
            }, leadingContent = { Cover(track, 42) }, headlineContent = {
                Text(track.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }, supportingContent = {
                Text(if (missing) "文件缺失，点按重新导入原文件" else
                    listOf(track.author, track.tags, time(track.duration)).filter { it.isNotBlank() }.joinToString(" · "),
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }, trailingContent = {
                Row {
                IconButton({ model.favorite(track) }, enabled = !model.busy) {
                    Icon(if (track.favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                        if (track.favorite) "取消收藏" else "收藏", tint = MaterialTheme.colorScheme.primary)
                }
                TrackMenu(model, track)
                }
            })
            HorizontalDivider()
        }
    }
}

@Composable
fun TeaRoom(service: PlaybackService, model: ListeningModel, onSave: () -> Unit) {
    val app = LocalContext.current.applicationContext
    val pool = remember { SoundPool.Builder().setMaxStreams(3).setAudioAttributes(
        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()).build() }
    val samples = remember { (bellSingles + gels)
        .associateWith { pool.load(app, it, 1) } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { pool.autoPause() }
    DisposableEffect(pool) { onDispose { pool.release() } }
    val gelStream = remember { intArrayOf(0) }
    var section by rememberSaveable { mutableIntStateOf(0) }
    Row(Modifier.fillMaxWidth().heightIn(min=70.dp), verticalAlignment=Alignment.CenterVertically) {
        Text("茶间",Modifier.weight(1f),style=MaterialTheme.typography.headlineLarge,
            fontWeight=androidx.compose.ui.text.font.FontWeight.Bold)
        Studio(model, service, onSave=onSave) { pool.autoPause() }
    }
    Segments(listOf("白噪音","小道具"),section) {
        if (section != it) pool.autoPause()
        section=it
    }
    key(section) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        if (section==0) Environment(service, model)
        else Props(service) { sound ->
            if (sound == 0 || sound in gels) {
                pool.stop(gelStream[0])
                gelStream[0] = if (sound == 0) 0 else pool.play(samples.getValue(sound),.4f,.4f,1,0,1f)
            } else pool.play(samples.getValue(sound),.4f,.4f,1,0,1f)
        }
    }
    }
}

@Composable
fun Settings(model: ListeningModel, service: PlaybackService) {
    val prefs = LocalContext.current.getSharedPreferences("listening", 0)
    var keep by remember { mutableStateOf(prefs.getBoolean("keep", false)) }
    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Sheet("外观") {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("系统", "日间", "夜间").forEachIndexed { index, name ->
                    FilterChip(model.theme == index, { model.appearance(index) }, label = { Text(name) })
                }
            }
        }
        HealthSettings()
        Sheet("播放偏好") {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("播放页保持亮屏", Modifier.weight(1f))
                Switch(keep, { keep = it; model.keepScreen = it; prefs.edit().putBoolean("keep", it).apply() })
            }
            OutlinedButton({
                service.timer(0)
                service.stopProps()
                service.stopBed()
                service.player.pause()
                service.ambience.pause()
            }) { Text("暂停全部声音并取消定时") }
        }
        Sheet("本地资料") {
            val context = LocalContext.current
            var erase by remember { mutableStateOf(false) }
            TextButton({ model.showWelcome() }, enabled = !model.busy) { Text("重新显示使用说明") }
            TextButton({ erase = true }, enabled = !model.busy) { Text("清除全部本地数据") }
            if (erase) AlertDialog(onDismissRequest = { erase = false },
                title = { Text("永久清除晚安茶的本机数据？") },
                text = { Text("将清除本应用的音声副本、自录声轨、封面、偏好和缓存并退出。此操作无法撤销，请先导出重要文件。外部原件和系统健康记录不受影响。") },
                confirmButton = { TextButton({
                    erase = false
                    if (!context.getSystemService(android.app.ActivityManager::class.java).clearApplicationUserData())
                        model.message = "系统未能清除，请到应用设置操作。"
                }) { Text("永久清除") } },
                dismissButton = { TextButton({ erase = false }) { Text("取消") } })
            Text("资料库共 ${model.tracks.size} 首。应用只保存所选文件的本机副本，卸载前请保留原文件。")
            Text("无需账号，不联网。仅在选择麦克风录音时使用麦克风。")
            Text("晚安茶 · 0.4.0")
        }
    }
}
