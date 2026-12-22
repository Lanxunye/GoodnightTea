package cn.goodnighttea.player

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.security.DigestOutputStream

data class Track(val id: String, val title: String, val author: String, val duration: Long,
                 val added: Long, val favorite: Boolean = false, val tags: String = "",
                 val notes: String = "", val cover: String = "", val extension: String = "audio") {
    fun matches(query: String) = listOf(title, author, tags).any { it.contains(query.trim(), true) }
    fun exportName() = title.map { if (it in "/\\:*?\"<>|" || it.isISOControl()) '_' else it }
        .joinToString("").take(64) + "." + extension
}

enum class Order(val label: String) {
    Newest("最新导入"), Oldest("最早导入"), Title("名称正序"), Reverse("名称倒序"),
    Short("时长从短到长"), Long("时长从长到短"), Manual("手动排序");

    fun apply(tracks: List<Track>, saved: List<String> = emptyList()) = when (this) {
        Manual -> {
            val byId = tracks.associateBy { it.id }.toMutableMap()
            saved.mapNotNull { byId.remove(it) } + byId.values.sortedByDescending { it.added }
        }
        Newest -> tracks.sortedByDescending { it.added }
        Oldest -> tracks.sortedBy { it.added }
        Title -> tracks.sortedBy { it.title.lowercase() }
        Reverse -> tracks.sortedByDescending { it.title.lowercase() }
        Short -> tracks.sortedBy { it.duration }
        Long -> tracks.sortedByDescending { it.duration }
    }
}

class Library(private val context: Context) {
    private val dir = File(context.filesDir, "library").apply { mkdirs() }
    fun file(id: String) = File(dir, "$id.audio")
    private fun metadata(id: String) = AtomicFile(File(dir, "$id.json"))

    fun load(): List<Track> = dir.listFiles().orEmpty().filter { it.extension == "json" }.mapNotNull {
        val id = it.nameWithoutExtension
        runCatching {
            val data = JSONObject(metadata(id).readFully().decodeToString())
            Track(id, data.getString("title"), data.optString("author"), data.getLong("duration"),
                data.getLong("added"), data.optBoolean("favorite"), data.optString("tags"),
                data.optString("notes"), data.optString("cover"), data.optString("extension", "audio"))
        }.getOrNull()
    }

    fun save(track: Track) {
        val data = JSONObject().put("title", track.title).put("author", track.author)
            .put("tags", track.tags).put("notes", track.notes).put("cover", track.cover)
            .put("extension", track.extension)
            .put("added", track.added).put("duration", track.duration).put("favorite", track.favorite)
        val meta = metadata(track.id)
        val stream = meta.startWrite()
        try {
            stream.write(data.toString().encodeToByteArray())
            meta.finishWrite(stream)
        } catch (e: Exception) {
            meta.failWrite(stream)
            throw e
        }
    }

    fun edit(track: Track, image: Uri?, oldCover: String) {
        val updated = if (image == null) track else {
            val bitmap = decodeCover(context, image, 1024)
            val target = File.createTempFile("cover", ".jpg", dir)
            target.outputStream().use {
                check(bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 90, it))
            }
            track.copy(cover = target.name)
        }
        save(updated)
        if (oldCover != updated.cover) removeCover(oldCover)
    }

    private fun removeCover(name: String) {
        if (name.matches(Regex("cover[0-9-]+[.]jpg"))) File(dir, name).delete()
    }

    fun delete(track: Track) {
        val audio = file(track.id)
        check(!audio.exists() || audio.delete())
        metadata(track.id).delete()
        removeCover(track.cover)
    }

    fun import(uri: Uri, recordingTitle: String? = null): Track? {
        val resolver = context.contentResolver
        val name = if (recordingTitle != null) requireNotNull(uri.lastPathSegment) else
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "未命名音声"
        val temp = File.createTempFile("incoming", ".tmp", dir)
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            requireNotNull(resolver.openInputStream(uri)).use { input ->
                DigestOutputStream(temp.outputStream(), digest).use { input.copyTo(it, 128 * 1024) }
            }
            val id = digest.digest().joinToString("") { "%02x".format(it) }
            val output = file(id)
            if (output.exists() && metadata(id).baseFile.exists()) return null
            val retriever = MediaMetadataRetriever()
            val track = try {
                retriever.setDataSource(temp.absolutePath)
                require(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
                val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                require(duration != null && duration > 0)
                Track(id, recordingTitle ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                    ?.takeIf { it.isNotBlank() } ?: name.substringBeforeLast('.'),
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST).orEmpty(),
                    duration, System.currentTimeMillis(), extension = name.substringAfterLast('.', "")
                        .lowercase().takeIf { it.matches(Regex("[a-z0-9]{1,8}")) } ?: "audio")
            } finally {
                retriever.release()
            }
            if (!metadata(id).baseFile.exists()) save(track)
            check(temp.renameTo(output))
            return track
        } finally {
            temp.delete()
        }
    }
}
