package cn.goodnighttea.player

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.*
import androidx.health.connect.client.request.*
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.*
import java.time.*

private const val notice = "仅在主动授权后，今日页读取睡眠、步数、活动能量、锻炼与心率变异性记录。仅在本机内存中计算七日参考和音声风格，不上传、不写入健康记录。HRV 仅展示，不参与推荐。可随时停止读取，并在健康连接中撤销权限。"

class HealthNotice : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { Surface(Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().padding(24.dp).verticalScroll(rememberScrollState())) {
                Text("晚安茶 · 健康数据", style = MaterialTheme.typography.headlineSmall)
                Text(notice)
                Button({ finish() }) { Text("返回") }
            }
        } } }
    }
}

private val permissions = listOf(SleepSessionRecord::class, StepsRecord::class,
    ActiveCaloriesBurnedRecord::class, ExerciseSessionRecord::class,
    HeartRateVariabilityRmssdRecord::class).map { HealthPermission.getReadPermission(it) }

@Composable
fun HealthSettings() {
    val context = LocalContext.current
    val prefs = context.getSharedPreferences("listening", 0)
    var enabled by remember { mutableStateOf(prefs.getBoolean("health", false)) }
    fun set(value: Boolean) { enabled = value; prefs.edit().putBoolean("health", value).apply() }
    val available = HealthConnectClient.getSdkStatus(context) == HealthConnectClient.SDK_AVAILABLE
    val request = rememberLauncherForActivityResult(PermissionController.createRequestPermissionResultContract()) {
        set(it.intersect(permissions.toSet()).isNotEmpty())
    }
    var error by remember { mutableStateOf(false) }
    Sheet("健康数据") {
        Text(notice)
        if (!available) Text("健康连接不可用或需要更新，今日将提供通用建议。")
        else {
            Button({ runCatching { request.launch(permissions.toSet()) }.onFailure { error = true } }) {
                Text(if (enabled) "调整授权" else "允许读取健康数据")
            }
            TextButton({ runCatching { context.startActivity(Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS)) }
                .onFailure { error = true } }) { Text("管理系统权限") }
        }
        if (enabled) OutlinedButton({ set(false) }) { Text("停止读取") }
        if (error) Text("请在系统设置的健康连接中管理权限。")
    }
}

data class Day(val sleep: Double? = null, val steps: Double? = null, val energy: Double? = null,
               val workout: Double? = null, val hrv: Double? = null) {
    fun values() = listOf(sleep, steps, energy, workout, hrv)
}

fun baseline(days: List<Day>) = (0..4).map { index ->
    val valid = days.take(7).mapNotNull { it.values()[index] }.filter { it > 0 && it.isFinite() }
    valid.takeIf { it.size >= 3 }?.average() to valid.size
}

fun suggestion(day: Day, history: List<Day>): String {
    val avg = baseline(history).map { it.first }
    fun high(value: Double?, i: Int, fallback: Double) =
        (value ?: 0.0) >= (avg[i]?.times(1.25) ?: fallback)
    return when {
        day.sleep != null && day.sleep > 0 && (day.sleep < 360 || (avg[0] ?: 0.0) - day.sleep >= 60) ->
            "慢声引导 · 长留白\n今晚可以试试短句和长停顿，后半段只留风声。"
        high(day.workout, 3, 30.0) -> "身体扫描 · 渐慢引导\n试试缓慢的分段引导，配合潮汐声。"
        high(day.steps, 1, 8000.0) || high(day.energy, 2, 400.0) ->
            "自然声景 · 少人声\n试试连贯的林间风声或海浪。"
        (day.sleep ?: 0.0) > 0 -> "轻叙事 · 场景漫游\n慢讲一个小故事，配上翻书声。"
        day.values().take(4).any { (it ?: 0.0) > 0 } -> "轻声陪伴 · 稳定节奏\n试试轻柔的室内环境声。"
        else -> "轻声陪伴 · 通用建议\n试试语速舒缓的轻声独白，配上连续的雨声。"
    }
}

private suspend inline fun <T> optional(block: () -> T): T? = try { block() }
catch (e: CancellationException) { throw e } catch (_: Exception) { null }

private suspend inline fun <reified T : Record> HealthConnectClient.records(range: TimeRangeFilter): List<T> {
    val all = mutableListOf<T>()
    var token: String? = null
    do {
        val result = readRecords(ReadRecordsRequest(T::class, range, pageToken = token))
        all.addAll(result.records)
        token = result.pageToken
    } while (token != null)
    return all
}

private suspend fun HealthConnectClient.readDay(now: ZonedDateTime, offset: Long, allowed: Set<String>): Day {
    val end = now.minusDays(offset)
    val midnight = end.toLocalDate().atStartOfDay(now.zone).toInstant()
    val range = TimeRangeFilter.between(midnight, end.toInstant())
    val sleepEnd = now.toInstant().minusSeconds(offset * 86400)
    val rest = TimeRangeFilter.between(sleepEnd.minusSeconds(86400), sleepEnd)
    val metrics = buildSet<androidx.health.connect.client.aggregate.AggregateMetric<*>> {
        if (permissions[1] in allowed) add(StepsRecord.COUNT_TOTAL)
        if (permissions[2] in allowed) add(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL)
    }
    val activity = if (metrics.isEmpty()) null else optional { aggregate(AggregateRequest(metrics, range)) }
    val sleep = if (permissions[0] !in allowed) null else optional {
        val metric = SleepSessionRecord.SLEEP_DURATION_TOTAL
        aggregate(AggregateRequest(setOf(metric), rest))[metric]?.toMillis()?.div(60000.0)
    }
    val exercise = if (permissions[3] !in allowed) null else optional {
        records<ExerciseSessionRecord>(range).filter { it.startTime >= midnight && it.endTime <= end.toInstant() }
            .maxOfOrNull { Duration.between(it.startTime, it.endTime).toMillis() / 60000.0 }
    }
    val hrv = if (permissions[4] !in allowed) null else optional {
        records<HeartRateVariabilityRmssdRecord>(range).map { it.heartRateVariabilityMillis }
            .takeIf { it.isNotEmpty() }?.average()
    }
    return Day(sleep?.takeIf { it > 0 }, activity?.get(StepsRecord.COUNT_TOTAL)?.toDouble(),
        activity?.get(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL)?.inKilocalories, exercise, hrv)
}

@Composable
fun Today(room: () -> Unit) {
    val context = LocalContext.current
    var days by remember { mutableStateOf(emptyList<Day>()) }
    var refresh by remember { mutableIntStateOf(0) }
    var status by remember { mutableStateOf("") }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { refresh++ }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { refresh = -1; days = emptyList(); status = "" }
    LaunchedEffect(refresh) {
        if (refresh < 0) return@LaunchedEffect
        days = emptyList()
        status = "可在设置中开启健康数据"
        if (!context.getSharedPreferences("listening", 0).getBoolean("health", false)) return@LaunchedEffect
        status = "正在读取已授权的项目…"
        days = withContext(Dispatchers.IO) {
            optional {
                val client = HealthConnectClient.getOrCreate(context)
                val allowed = client.permissionController.getGrantedPermissions().intersect(permissions.toSet())
                if (allowed.isEmpty()) return@optional emptyList<Day>()
                val now = ZonedDateTime.now()
                (0L..7L).map { client.readDay(now, it, allowed) }
            }.orEmpty()
        }
        status = if (days.isEmpty()) "健康连接不可用或未获授权" else "仅作音声风格参考，缺失或不可读的项目显示为 —"
    }
    val day = days.firstOrNull() ?: Day()
    var expanded by remember { mutableStateOf(false) }
    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Sheet("今日音声风格") {
            Text(suggestion(day, days.drop(1)))
            Text(status)
            Button(room) { Text("去茶间听听") }
        }
        if (days.isNotEmpty()) Sheet("近 24 小时睡眠与今日活动") {
            val names = listOf("睡眠 · 分钟", "步数", "活动 · 千卡", "最长锻炼 · 分钟", "HRV · RMSSD 毫秒")
            fun format(n: Double?) = n?.let { "%.1f".format(it) } ?: "—"
            names.forEachIndexed { i, name -> Text("$name    ${format(day.values()[i])}") }
            TextButton({ expanded = !expanded }) { Text("个人基线 · 此前七天") }
            if (expanded) {
                Text("仅统计正值，至少三天有效才采用均值。HRV 仅展示。")
                baseline(days.drop(1)).forEachIndexed { i, (mean, count) ->
                    Text("${names[i]}    ${format(mean)} · $count 天")
                }
            }
        }
    }
}
