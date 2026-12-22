package cn.goodnighttea.player

import android.os.SystemClock
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import kotlinx.coroutines.delay

private val Red @Composable get() = MaterialTheme.colorScheme.primary
private val Cream = Color(0xFFF5F2F0)
private val Ink = Color(0xFF302E2E)
private val Mist @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant

@Composable
fun TeaApp(model: ListeningModel) {
    val dark = model.theme == 2 || (model.theme == 0 && isSystemInDarkTheme())
    val accent = Color(0xFF923134)
    MaterialTheme(colorScheme = if (dark) darkColorScheme(
        primary = Color(0xFFFFB4A4), onPrimary = Color(0xFF4C1F1A),
        background = Color(0xFF161315), surface = Color(0xFF241F21),
        secondaryContainer = Color(0xFF583735), onSecondaryContainer = Color(0xFFFFDAD2))
        else lightColorScheme(primary = accent, background = Cream,
        onBackground = Ink, surface = Color.White, onSurface = Ink,
        secondaryContainer = Color(0xFFF6E3DC), onSecondaryContainer = accent)) {
        if (!model.accepted) {
            Welcome(model::accept)
            return@MaterialTheme
        }
        val titles = listOf("播放", "资料库", "茶间", "今日", "设置")
        val icons = listOf(Icons.Default.PlayArrow, Icons.AutoMirrored.Filled.List,
            Icons.Default.Notifications, Icons.Default.FavoriteBorder, Icons.Default.Settings)
        var tab by rememberSaveable { mutableIntStateOf(0) }
        val view = androidx.compose.ui.platform.LocalView.current
        val activity = androidx.activity.compose.LocalActivity.current
        SideEffect {
            activity?.let {
                val controller = androidx.core.view.WindowCompat.getInsetsController(it.window, view)
                controller.isAppearanceLightStatusBars = !dark
                controller.isAppearanceLightNavigationBars = !dark
            }
        }
        DisposableEffect(tab, model.keepScreen) {
            view.keepScreenOn = tab == 0 && model.keepScreen
            onDispose { view.keepScreenOn = false }
        }
        val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), model::importFiles)
        val pick = { picker.launch(arrayOf("audio/*", "video/mp4")) }
        val bar = remember { SnackbarHostState() }
        LaunchedEffect(model.message) {
            model.message?.let { bar.showSnackbar(it); model.message = null }
        }
        Scaffold(snackbarHost = { SnackbarHost(bar) }, bottomBar = {
            NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
                titles.forEachIndexed { i, title ->
                    NavigationBarItem(tab == i, { tab = i }, icon = {
                            if (i==2) Cup(Modifier.size(26.dp),LocalContentColor.current) else Icon(icons[i], null)
                        }, colors=NavigationBarItemDefaults.colors(selectedIconColor=Red,selectedTextColor=Red,
                            indicatorColor=Color.Transparent),
                        label = { Text(title) })
                }
            }
        }) { insets ->
            Column(Modifier.fillMaxSize().padding(insets).padding(horizontal = 20.dp)) {
                if(tab!=2) Row(Modifier.fillMaxWidth().heightIn(min = 68.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (tab==0) Cup(Modifier.padding(end=9.dp).size(26.dp),Red)
                    Text(if (tab == 0) "晚安茶" else titles[tab], fontSize = if(tab==0) 23.sp else 32.sp, fontWeight = FontWeight.Bold,
                        modifier = Modifier.weight(1f))
                    if (tab == 1 || (tab==0 && model.tracks.isNotEmpty())) {
                        QueueButton(model)
                        IconButton(pick, enabled = !model.busy) { Icon(Icons.Default.Add, "导入音声", tint = Red) }
                    }
                }
                if (model.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                val service = model.service
                if (service == null) Text("正在准备播放器…")
                else when (tab) {
                    0 -> Listening(model, service, pick)
                    1 -> Collection(model, service, pick) { tab = 0 }
                    2 -> TeaRoom(service, model) { tab=1 }
                    3 -> Today { tab = 2 }
                    4 -> Settings(model, service)
                }
            }
        }
    }
}

@Composable
private fun Welcome(accept: () -> Unit) {
    var adult by rememberSaveable { mutableStateOf(false) }
    var read by rememberSaveable { mutableStateOf(false) }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(26.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Spacer(Modifier.height(20.dp))
            Artwork(88)
            Text("晚安茶", fontSize = 32.sp, fontWeight = FontWeight.Bold)
            Text("一杯茶的时间，慢慢安静下来。", color = Mist)
            Sheet("开始聆听前") {
                Text("选择的音频会在本机保存一份副本。请保留原文件，卸载应用会移除资料库。")
                Text("播放时可以锁屏或设置定时关闭。睡前请先调低音量。")
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(adult, { adult = it })
                    Text("已满十八岁")
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(read, { read = it })
                    Text("已阅读使用说明")
                }
                Button(accept, Modifier.fillMaxWidth(), enabled = adult && read) { Text("开始聆听") }
            }
        }
    }
}

@Composable
fun Artwork(size: Int) {
    Image(painterResource(R.drawable.tea_icon), null, Modifier.size(size.dp).clip(RoundedCornerShape(24.dp)))
}

@Composable
fun Sheet(title: String, body: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface, RoundedCornerShape(20.dp)).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        body()
    }
}

@Composable
private fun Listening(model: ListeningModel, service: PlaybackService, pick: () -> Unit) {
    val player = service.player
    val now = clockTick()
    val track = model.tracks.firstOrNull { it.id == player.currentMediaItem?.mediaId }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Spacer(Modifier.height(if (track==null) 40.dp else 8.dp))
        BoxWithConstraints(Modifier.fillMaxWidth(),contentAlignment=Alignment.Center) {
            val side = minOf(334, (maxWidth.value*.81f).toInt(),
                (androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp*.33f).toInt().coerceAtLeast(168))
            Cover(track,side)
        }
        Spacer(Modifier.height(6.dp))
        if (track == null) {
            Text("今晚想听什么？",fontSize=23.sp,fontWeight=FontWeight.Bold)
            Text("从文件导入，或在茶间录制自己的助眠声轨。",fontSize=14.sp,color=Mist)
            Spacer(Modifier.height(4.dp))
            Button(pick,Modifier.height(52.dp).widthIn(min=178.dp),enabled=!model.busy) {
                Icon(Icons.Default.Add,null); Text(" 导入音声",fontSize=17.sp)
            }
            return@Column
        }
        Text("第 ${player.currentMediaItemIndex+1} 首  /  共 ${player.mediaItemCount} 首", color = Mist, fontSize = 13.sp)
        Text(track.title, fontSize = 21.sp, fontWeight = FontWeight.SemiBold, maxLines = 2,
            overflow = TextOverflow.Ellipsis)
        if (track.author.isNotBlank()) Text(track.author, color = Mist)
        if (track.notes.isNotBlank()) Text(track.notes, color = Mist, maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (player.playerError != null) Text("无法播放这条音声，请检查文件或选择其他曲目。", color = Red)
        var drag by remember(track.id) { mutableStateOf<Float?>(null) }
        val length = player.duration.takeIf { it > 0 } ?: track.duration
        val position = drag?.toLong() ?: player.currentPosition
        Column {
            Slider(drag ?: position.toFloat(), { drag = it }, valueRange = 0f..length.toFloat(),
                onValueChangeFinished = { drag?.let { player.seekTo(it.toLong()) }; drag = null })
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(time(position), color = Mist)
                Text(time(length), color = Mist)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically) {
            IconButton({ service.playIndex(player.previousMediaItemIndex.takeIf { it >= 0 } ?: (player.mediaItemCount - 1)) }) {
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "上一首")
            }
            IconButton({ player.seekTo((position - 15000).coerceAtLeast(0)) }) { Text("−15", color = Red) }
            FilledIconButton({
                when {
                    player.isPlaying -> player.pause()
                    player.playbackState == Player.STATE_ENDED || player.playerError != null -> service.playIndex(player.currentMediaItemIndex)
                    else -> player.play()
                }
            }, Modifier.size(76.dp)) {
                if (player.isPlaying) Text("Ⅱ", fontSize = 24.sp, fontWeight = FontWeight.Black)
                else Icon(Icons.Default.PlayArrow, "播放", Modifier.size(38.dp))
            }
            IconButton({ player.seekTo((position + 15000).coerceAtMost(length)) }) { Text("+15", color = Red) }
            IconButton({ service.playIndex(player.nextMediaItemIndex.takeIf { it >= 0 } ?: 0) }) {
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "下一首")
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            Choice(service.mode.label, Mode.entries.map { it.label }) { service.chooseMode(Mode.entries[it]) }
            val rates = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f)
            Choice("${player.playbackParameters.speed}×", rates.map { "$it×" }) { service.speed(rates[it]) }
            Timer(if (service.sleepAtEnd) "本首结束" else countdown(service.deadline, now), true, service::timer)
        }
    }
}

@Composable
fun clockTick(): Long {
    var now by remember { mutableLongStateOf(SystemClock.uptimeMillis()) }
    LaunchedEffect(Unit) { while (true) { delay(350); now = SystemClock.uptimeMillis() } }
    return now
}

fun time(ms: Long): String {
    val seconds = ms.coerceAtLeast(0) / 1000
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

private fun countdown(deadline: Long, now: Long) = if (deadline == 0L) "定时" else time(deadline - now)

@Composable
private fun Choice(current: String, choices: List<String>, select: (Int) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        TextButton({ expanded = true }) { Text(current) }
        DropdownMenu(expanded, { expanded = false }) {
            choices.forEachIndexed { i, text ->
                DropdownMenuItem({ Text(text) }, { expanded = false; select(i) })
            }
        }
    }
}

@Composable
fun Timer(label: String, allowEnd: Boolean, select: (Int) -> Unit) {
    val minutes = listOf(0, 10, 15, 30, 45, 60, 90) + if (allowEnd) listOf(-1) else emptyList()
    var custom by remember { mutableStateOf(false) }
    Choice(label, minutes.map { when(it) { 0 -> "关闭定时"; -1 -> "本首结束"; else -> "$it 分钟" } } + "自定义") {
        if (it == minutes.size) custom = true else select(minutes[it])
    }
    if (custom) {
        var input by remember { mutableStateOf("") }
        AlertDialog(onDismissRequest = { custom = false }, title = { Text("定时关闭") },
            text = { OutlinedTextField(input, { input = it.filter(Char::isDigit).take(3) },
                label = { Text("1 至 240 分钟") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number)) },
            confirmButton = { TextButton({ select(input.toInt()); custom = false },
                enabled = (input.toIntOrNull() ?: 0) in 1..240) { Text("确定") } },
            dismissButton = { TextButton({ custom = false }) { Text("取消") } })
    }
}
