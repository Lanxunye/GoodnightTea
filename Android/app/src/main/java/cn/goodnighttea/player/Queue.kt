package cn.goodnighttea.player

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
fun QueueButton(model: ListeningModel) {
    var open by remember { mutableStateOf(false) }
    IconButton({ open = true }, enabled = model.tracks.isNotEmpty() && !model.busy) {
        Icon(Icons.AutoMirrored.Filled.List, "播放队列")
    }
    if (!open) return
    val rows = remember(model.tracks) { model.tracks.toMutableStateList() }
    fun move(i: Int, j: Int) {
        if (i in rows.indices && j in rows.indices) rows.add(j, rows.removeAt(i))
    }
    AlertDialog(onDismissRequest = { open = false }, title = { Text("调整播放顺序") },
        text = {
            LazyColumn(Modifier.heightIn(max = 400.dp)) {
                itemsIndexed(rows, key = { _, t -> t.id }) { i, track ->
                    Row(Modifier.fillMaxWidth().height(60.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Menu, "拖动排序", Modifier.size(40.dp).pointerInput(track.id) {
                            var distance = 0f
                            detectDragGestures(onDragStart = { distance = 0f }) { change, offset ->
                                change.consume()
                                distance += offset.y
                                if (kotlin.math.abs(distance) >= 30.dp.toPx()) {
                                    val current = rows.indexOf(track)
                                    move(current, current + if (distance > 0) 1 else -1)
                                    distance = 0f
                                }
                            }
                        }.padding(8.dp))
                        Text(track.title, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                        IconButton({ move(i, i-1) }, enabled = i > 0) { Text("↑") }
                        IconButton({ move(i, i+1) }, enabled = i < rows.lastIndex) { Text("↓") }
                    }
                }
            }
        }, confirmButton = { Button({ model.reorder(rows.toList()); open = false }) { Text("保存顺序") } },
        dismissButton = { TextButton({ open = false }) { Text("取消") } })
}
