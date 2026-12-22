package cn.goodnighttea.player

import android.content.Context
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import java.io.File

fun decodeCover(context: Context, uri: Uri, limit: Int) =
    ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
        val size = maxOf(info.size.width, info.size.height)
        decoder.setTargetSampleSize(((size - 1) / limit + 1).coerceAtLeast(1))
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    }

@Composable
fun Cover(track: Track?, size: Int, preview: Uri? = null) {
    val context = LocalContext.current
    val source = preview ?: track?.cover?.takeIf { it.isNotEmpty() }
        ?.let { Uri.fromFile(File(context.filesDir, "library/$it")) }
    val bitmap by produceState<android.graphics.Bitmap?>(null, source, size) {
        value = null
        if (source != null) value = withContext(Dispatchers.IO) {
            runCatching { decodeCover(context, source, size * 4) }.getOrNull()
        }
    }
    val image = bitmap
    if (image == null) RecordCover(size)
    else Image(image.asImageBitmap(), null, Modifier.size(size.dp).clip(RoundedCornerShape(16.dp)),
        contentScale = ContentScale.Crop)
}

@Composable
fun TrackMenu(model: ListeningModel, track: Track) {
    var menu by remember { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    val export = rememberLauncherForActivityResult(CreateDocument("application/octet-stream")) {
        if (it != null) model.export(track, it)
    }
    Box {
        IconButton({ menu = true }, enabled = !model.busy) { Icon(Icons.Default.MoreVert, "管理音声") }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text("封面与资料") }, { menu = false; editing = true })
            DropdownMenuItem({ Text("导出音频") }, { menu = false; export.launch(track.exportName()) },
                enabled = track.id !in model.missing)
            DropdownMenuItem({ Text("从资料库删除") }, { menu = false; deleting = true })
        }
    }
    if (deleting) AlertDialog(onDismissRequest = { deleting = false },
        title = { Text("删除《${track.title}》？") },
        text = { Text("将永久移除本机副本、封面与资料，外部原件保留。自录声轨可能只有这一份，请先导出。") },
        confirmButton = { TextButton({ deleting = false; model.remove(track) }, enabled = !model.busy) { Text("永久删除") } },
        dismissButton = { TextButton({ deleting = false }) { Text("取消") } })
    if (editing) {
        var title by rememberSaveable { mutableStateOf(track.title) }
        var author by rememberSaveable { mutableStateOf(track.author) }
        var tags by rememberSaveable { mutableStateOf(track.tags) }
        var notes by rememberSaveable { mutableStateOf(track.notes) }
        var image by rememberSaveable { mutableStateOf<Uri?>(null) }
        var clear by rememberSaveable { mutableStateOf(false) }
        val picker = rememberLauncherForActivityResult(OpenDocument()) { if (it != null) image = it }
        AlertDialog(onDismissRequest = { editing = false }, title = { Text("封面与资料") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Cover(if (clear) null else track, 98, image)
                    Row {
                        TextButton({ picker.launch(arrayOf("image/*")) }) { Text("选择图片") }
                        TextButton({ clear = true; image = null }) { Text("移除封面") }
                    }
                    OutlinedTextField(title, { title = it.take(120) }, label = { Text("标题") }, singleLine = true)
                    OutlinedTextField(author, { author = it.take(120) }, label = { Text("作者") }, singleLine = true)
                    OutlinedTextField(tags, { tags = it.take(240) }, label = { Text("标签") })
                    OutlinedTextField(notes, { notes = it.take(2000) }, label = { Text("简介") })
                }
            }, confirmButton = { Button({
                model.edit(track.copy(title = title.trim(), author = author.trim(), tags = tags.trim(),
                    notes = notes.trim(), cover = if (clear) "" else track.cover), image, track.cover)
                editing = false
            }, enabled = title.isNotBlank() && !model.busy) { Text("保存") } },
            dismissButton = { TextButton({ editing = false }) { Text("取消") } })
    }
}
