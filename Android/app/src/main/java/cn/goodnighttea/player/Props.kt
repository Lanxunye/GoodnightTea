package cn.goodnighttea.player

import android.content.Context
import android.hardware.*
import android.media.MediaPlayer
import android.os.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.semantics.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.*
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlin.math.*

val bellSingles = listOf(R.raw.hand_bell, R.raw.bell7, R.raw.bell9, R.raw.bell11)
val bellLoops = listOf(R.raw.bell3loop, R.raw.bell7loop, R.raw.bell9loop, R.raw.bell11loop)
val tones = listOf("黄铜", "自然", "古董", "银铃")
val beats = listOf(2,6,10,16)

fun bellSeconds(h: String, m: String, s: String): Int? {
    val parts = listOf(h,m,s).map { if (it.isBlank()) 0 else it.toIntOrNull() ?: return null }
    if (parts[0] !in 0..24 || parts[1] !in 0..59 || parts[2] !in 0..59) return null
    return (parts[0]*3600 + parts[1]*60 + parts[2]).takeIf { it in 1..86400 }
}

class Loop(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private var audio: MediaPlayer? = null
    var active by mutableStateOf(false)
    var scheduled by mutableStateOf(false)
    var volume by mutableFloatStateOf(.22f)
    var error by mutableStateOf(false)
    fun adjust(value: Float) { volume = value; audio?.setVolume(value,value) }
    fun start(id: Int, seconds: Int, delayMinutes: Int = 0) {
        stop()
        error = false
        active = true
        scheduled = delayMinutes > 0
        handler.postDelayed({
            scheduled = false
            runCatching {
                val p = requireNotNull(MediaPlayer.create(context, id))
                audio = p
                p.isLooping = true
                p.setOnErrorListener { _,_,_ -> stop(); error = true; true }
                adjust(volume)
                p.start()
                if (seconds > 0) handler.postDelayed({ stop() }, seconds * 1000L)
            }.onFailure { stop(); error = true }
        }, delayMinutes * 60000L)
    }
    fun stop() {
        handler.removeCallbacksAndMessages(null)
        audio?.release()
        audio = null
        active = false
        scheduled = false
    }
}

@Composable
fun Choices(labels: List<String>, selected: Int, choose: (Int) -> Unit) {
    if (labels.size in 2..5 && labels.all { it.length <= 5 }) {
        Segments(labels,selected,choose)
        return
    }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        labels.forEachIndexed { i, text -> FilterChip(i == selected, { choose(i) }, label = { Text(text) }) }
    }
}

@Composable
fun Props(service: PlaybackService, hit: (Int) -> Unit) {
    val context = LocalContext.current
    val prefs = context.getSharedPreferences("listening", 0)
    var tab by remember { mutableIntStateOf(0) }
    val bell = service.bell
    val fire = service.fire
    val beat = service.beat
    var shake by remember { mutableStateOf(false) }
    var foreground by remember { mutableStateOf(true) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { foreground = false; service.stopProps() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { foreground = true }
    DisposableEffect(Unit) { onDispose { bell.stop() } }
    Sheet("小道具") {
        Choices(listOf("女仆摇铃","史莱姆","香薰蜡烛","脑波"), tab) { if (it != tab) bell.stop(); tab = it }
        if (listOf(bell, fire, beat).any { it.error }) Text("音效播放失败，请重试")
        when (tab) {
            0 -> {
                var tone by remember { mutableIntStateOf(prefs.getInt("tone",0)) }
                var seconds by remember { mutableIntStateOf(prefs.getInt("seconds",5)) }
                var custom by remember { mutableStateOf(false) }
                var pulse by remember { mutableLongStateOf(0L) }
                fun ring() {
                    val now = SystemClock.elapsedRealtime()
                    if (!bell.active && now - pulse > 280) { pulse = now; hit(bellSingles[tone]) }
                }
                fun duration(n: Int) { bell.stop(); seconds = n; prefs.edit().putInt("seconds",n).apply() }
                Choices(tones,tone) { bell.stop(); tone = it; prefs.edit().putInt("tone",it).apply() }
                if (shake && foreground) Motion { ring() }
                val swing = remember { Animatable(0f) }
                LaunchedEffect(pulse,bell.active) {
                    if (pulse > 0 || bell.active) do {
                        swing.animateTo(18f,tween(100)); swing.animateTo(-14f,tween(150)); swing.animateTo(0f,tween(130))
                    } while (bell.active)
                }
                val night = MaterialTheme.colorScheme.surface.luminance() < .4f
                Canvas(Modifier.fillMaxWidth().height(198.dp)
                    .clickable(onClickLabel = "摇铃一次") { ring() }) { handBell(swing.value,night) }
                Text("长柄女仆呼唤铃",Modifier.align(Alignment.CenterHorizontally),style=MaterialTheme.typography.titleMedium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("晃动触发", Modifier.weight(1f)); Switch(shake,{ shake = it })
                }
                val lengths = listOf(5,30,60,300)
                Choices(listOf("5 秒","30 秒","1 分","5 分","自定义"), lengths.indexOf(seconds).let { if (it<0) 4 else it }) {
                    if (it==4) custom=true else duration(lengths[it])
                }
                if (custom) {
                    var parts by remember { mutableStateOf(listOf("","","")) }
                    val total = bellSeconds(parts[0],parts[1],parts[2])
                    Row { parts.forEachIndexed { i, v ->
                        OutlinedTextField(v,{ n -> parts = parts.toMutableList().also { it[i]=n.filter(Char::isDigit).take(2) } },
                            Modifier.weight(1f),label={ Text(listOf("时","分","秒")[i]) },keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number))
                    } }
                    TextButton({ duration(total!!); custom=false },enabled=total!=null) { Text("确定 · 1 秒至 24 小时") }
                }
                Button({ if (bell.active) bell.stop() else bell.start(bellLoops[tone],seconds) }) {
                    Text(if (bell.active) "停止摇铃" else "持续摇铃 · $seconds 秒")
                }
            }
            1 -> Gel(hit)
            2 -> {
                var wait by remember { mutableIntStateOf(0) }
                var burn by remember { mutableStateOf("30") }
                val lit = fire.active && !fire.scheduled
                val flicker = rememberInfiniteTransition(label="烛光").animateFloat(.86f,1.08f,
                    infiniteRepeatable(tween(670),RepeatMode.Reverse),label="火焰")
                Canvas(Modifier.fillMaxWidth().height(208.dp)) { aroma(lit,flicker.value) }
                var fireplace by remember { mutableIntStateOf(prefs.getInt("fireplace", 0)) }
                Choices(listOf("室内壁炉", "长烛火"), fireplace) {
                    if (it != fireplace) {
                        fire.stop()
                        fireplace = it
                        prefs.edit().putInt("fireplace", it).apply()
                    }
                }
                val delays=listOf(0,1,5,10,30)
                Choices(delays.map { if (it==0) "立即" else "$it 分后" },wait) { wait=it }
                OutlinedTextField(burn,{ burn=it.filter(Char::isDigit).take(3) },label={ Text("燃烧分钟 · 0 不限，最多 480") },
                    keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number))
                Slider(fire.volume,fire::adjust)
                Button({ if (fire.active) fire.stop() else fire.start(if (fireplace == 0) R.raw.fire_bed else R.raw.candle,burn.toInt()*60,delays[wait]) },
                    enabled=fire.active || (burn.toIntOrNull() ?: -1) in 0..480) {
                    Text(if (fire.scheduled) "取消预约" else if (lit) "熄灭" else "点燃蜡烛")
                }
            }
            else -> {
                val night = MaterialTheme.colorScheme.surface.luminance() < .4f
                val phase = if (beat.active) rememberInfiniteTransition(label="双耳节拍")
                    .animateFloat(0f,2f*PI.toFloat(),infiniteRepeatable(tween(3000,easing=LinearEasing)),label="波形") else null
                Canvas(Modifier.fillMaxWidth().height(148.dp)) {
                    beatArt(service.preset,phase?.value ?: 0f,night)
                }
                Text("双耳节拍 · 戴立体声耳机，从低音量试听")
                Choices(beats.map { "$it Hz" }, service.preset) { beat.stop(); service.preset=it }
                val half=beats[service.preset]/2
                Text("左耳 ${180-half} Hz   右耳 ${180+half} Hz")
                val times=listOf(5,15,30)
                Choices(times.map { "$it 分钟" },service.beatTime) { beat.stop(); service.beatTime=it }
                Slider(beat.volume,beat::adjust)
                Button({ if (beat.active) beat.stop() else beat.start(
                    listOf(R.raw.beat2,R.raw.beat6,R.raw.beat10,R.raw.beat16)[service.preset],times[service.beatTime]*60) }) {
                    Text(if (beat.active) "停止节拍" else "播放双耳节拍")
                }
            }
        }
        if (fire.active || beat.active || bell.active) OutlinedButton(service::stopProps) { Text("停止所有道具") }
    }
}

@Composable
private fun Motion(ring: () -> Unit) {
    val manager = LocalContext.current.getSystemService(SensorManager::class.java) ?: return
    val sensor = manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    val action by rememberUpdatedState(ring)
    if (sensor == null) { Text("未检测到加速度传感器，可点按摇铃"); return }
    DisposableEffect(manager) {
        val listener = object : SensorEventListener {
            var previous = 0L
            var direction = 0f
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            override fun onSensorChanged(event: SensorEvent) {
                val x = event.values.maxBy { abs(it) }
                if (abs(x)<15) return
                if (x*direction<0 && event.timestamp-previous in 40000000L..450000000L) {
                    action(); direction=0f
                } else { previous=event.timestamp; direction=x }
            }
        }
        manager.registerListener(listener,sensor,SensorManager.SENSOR_DELAY_GAME)
        onDispose { manager.unregisterListener(listener) }
    }
}

@Composable
private fun ColumnScope.Gel(hit: (Int) -> Unit) {
    val prefs = LocalContext.current.getSharedPreferences("listening",0)
    val names = listOf("随动作") + gelNames + "静音"
    var choice by remember { mutableIntStateOf(prefs.getInt("gelSoundReal",0).coerceIn(names.indices)) }
    val play by rememberUpdatedState(hit)
    val current by rememberUpdatedState(choice)
    var offset by remember { mutableStateOf(Offset.Zero) }
    var contact by remember { mutableFloatStateOf(0f) }
    var pressed by remember { mutableStateOf(false) }
    val pressure = animateFloatAsState(if (pressed) 1f else 0f,spring(.56f,340f),label="按压")
    val lean = animateOffsetAsState(offset,spring(if (pressed) .88f else .46f,if (pressed) 950f else 210f),label="回弹")
    val dark = MaterialTheme.colorScheme.surface.luminance() < .4f
    fun trigger(phase:Int) {
        if (current == 0) play(phase)
        else gels.getOrNull(current-1)?.let { play(it) }
    }
    Canvas(Modifier.fillMaxWidth().height(232.dp).clip(RoundedCornerShape(28.dp))
        .semantics { onClick("按压史莱姆") { trigger(R.raw.gel); true } }
        .pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                contact = ((down.position.x-size.width/2f)/(size.height*.4f)).coerceIn(-1f,1f)
                pressed=true
                trigger(R.raw.gel)
                var last=down.uptimeMillis
                var point=down.position
                try {
                    val released = drag(down.id) { change ->
                        change.consume()
                        offset=(change.position-down.position)*(150f/size.height)
                        if (change.uptimeMillis-last > (if(current==0) 260L else 550L) &&
                            (change.position-point).getDistance() > 8.dp.toPx()) {
                            trigger(R.raw.gelwetrub)
                            last=change.uptimeMillis
                            point=change.position
                        }
                    }
                    if (released && current==0) play(R.raw.gelorganic)
                } finally {
                    offset=Offset.Zero
                    pressed=false
                }
            }
        }) { slime(lean.value,pressure.value,contact,dark) }
    Text("按住揉捏，拖动拉伸，松开回弹",Modifier.align(Alignment.CenterHorizontally),
        color=MaterialTheme.colorScheme.onSurfaceVariant,style=MaterialTheme.typography.bodySmall)
    HorizontalDivider(color=MaterialTheme.colorScheme.onSurface.copy(.09f))
    Row(verticalAlignment=Alignment.CenterVertically) {
        Text("触碰音效",Modifier.weight(1f),style=MaterialTheme.typography.titleMedium)
        Text("点选试听",style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
    }
    names.chunked(4).forEachIndexed { row, labels ->
        Segments(labels,choice-row*4) {
            choice = row*4+it
            prefs.edit().putInt("gelSoundReal",choice).apply()
            play(if(choice == 0) R.raw.gel else gels.getOrNull(choice-1) ?: 0)
        }
    }
}
