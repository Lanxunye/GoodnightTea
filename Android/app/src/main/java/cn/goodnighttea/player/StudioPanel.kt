package cn.goodnighttea.player

import android.os.SystemClock
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardType

val gels = listOf(R.raw.gelorganic,R.raw.gel,R.raw.gelwetrub,
    R.raw.gelstickysqueeze,R.raw.gelstretch,R.raw.gelwetsquelch)
val gelNames = listOf("咕叽","揉捏","湿润摩擦","黏压","拉丝","水泡")

@Composable
fun Mixer(state: StudioState, now: Long) {
    val mix = state.mix
    Text("只录下方混音 · 立体声 M4A，临时文件约 10 MB/分钟",style=MaterialTheme.typography.bodySmall)
    Sheet("小道具") {
        EffectPanel(mix,true,now)
        HorizontalDivider()
        EffectPanel(mix,false,now)
        Text("点 + 秒数开始计时，再点可续时。两种音效可同时使用。",style=MaterialTheme.typography.bodySmall)
    }
    Sheet("脑波 · 双耳节拍") {
        var i by remember { mutableIntStateOf(beats.indexOf(mix.beat)+1) }
        Choices(listOf("关闭")+beats.map { "$it Hz" },i) { i=it; mix.beat=beats.getOrNull(it-1) ?: 0 }
        if (i>0) {
            Text("左右声道分别录制，建议戴耳机低音量试听。")
            Gain("节拍",mix.beatGain) { mix.beatGain=it }
        }
    }
    Sheet("底声与烛火") {
        var base by remember { mutableIntStateOf(mix.nature) }
        var flame by remember { mutableIntStateOf(mix.flame) }
        val titles=listOf("雨声","溪水","鸟鸣","风声","白噪音","粉红噪音","棕噪音")
        if (state.recording) Text(titles[base]) else Choices(titles,base) {
            base=it; mix.nature=it; mix.type=Noise.entries.getOrNull(it-4) ?: Noise.White
        }
        Gain("底声",mix.noise) { mix.noise=it }
        if (!state.recording) Segments(listOf("轻柔烛火","篝火"),flame) { flame=it; mix.flame=it }
        Gain("烛火",mix.fire) { mix.fire=it }
    }
}

@Composable
private fun Gain(name:String, initial:Float, change:(Float)->Unit) {
    var value by remember { mutableFloatStateOf(initial) }
    Text("$name  ${(value*100).toInt()}%")
    Slider(value,{ value=it; change(it) })
}

@Composable
private fun EffectPanel(mix:Mix, bell:Boolean, tick:Long) {
    val prefs=LocalContext.current.getSharedPreferences("listening",0)
    val key=if (bell) "studioBell" else "studioGel"
    val fx=if (bell) mix.bell else mix.gel
    var seconds by remember { mutableIntStateOf(prefs.getInt(key,5)) }
    var tone by remember { mutableIntStateOf(fx.tone) }
    var editing by remember { mutableStateOf(false) }
    val remaining = fx.until-SystemClock.elapsedRealtime()
    val active = remaining>0 && mix.ready
    val enabled = tick>=0 && mix.ready
    Row(verticalAlignment=Alignment.CenterVertically) {
        Text(if (bell) "摇铃" else "史莱姆",Modifier.weight(1f))
        TextButton({ editing=true }) { Text("每次 $seconds 秒 ▾") }
    }
    val select: (Int)->Unit = { tone=it; fx.tone=it }
    if (bell) Choices(tones,tone,select)
    else gelNames.chunked(3).forEachIndexed { i,row -> Segments(row,tone-i*3) { select(i*3+it) } }
    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) {
        TextButton({ mix.tap((if (bell) bellSingles else gels)[tone]) },enabled=enabled) { Text("单次") }
        TextButton({ fx.until=if(active) 0 else Long.MAX_VALUE },enabled=enabled) { Text(if(active) "停止" else "连续") }
        TextButton({ fx.add(seconds,SystemClock.elapsedRealtime()) },enabled=enabled) { Text("+$seconds 秒") }
    }
    if (active && fx.until!=Long.MAX_VALUE) Text("剩余 ${(remaining+999)/1000} 秒")
    if (editing) {
        var input by remember { mutableStateOf(seconds.toString()) }
        AlertDialog(onDismissRequest={ editing=false },title={ Text("每次添加的秒数") },text={
            OutlinedTextField(input,{ input=it.filter(Char::isDigit).take(5) },label={ Text("1 至 86400 秒") },
                keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number))
        },confirmButton={ TextButton({
            seconds=input.toInt(); prefs.edit().putInt(key,seconds).apply(); editing=false
        },enabled=(input.toIntOrNull() ?: 0) in 1..86400) { Text("确定") } })
    }
}
