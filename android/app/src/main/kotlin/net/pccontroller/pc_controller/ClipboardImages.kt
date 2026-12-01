package net.pccontroller.pc_controller

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors

class ClipboardImageProvider : FileProvider()

private const val maxClipboardImage = 16 * 1024 * 1024
private val imageWorker = Executors.newSingleThreadExecutor()

private class ClipboardImageError(val code: String) : RuntimeException()

internal fun MainActivity.configureClipboardImages(messenger: BinaryMessenger) {
    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    MethodChannel(messenger, "pc_controller/clipboard_images").setMethodCallHandler { call, result ->
        try {
            if (!hasWindowFocus()) throw ClipboardImageError("unavailable")
            when (call.method) {
                "read" -> {
                    val clip = clipboard.primaryClip ?: throw ClipboardImageError("empty")
                    val uri = if (clip.itemCount > 0) clip.getItemAt(0).uri else null
                    if (uri?.scheme != "content" ||
                        (!clip.description.hasMimeType("image/*") &&
                            contentResolver.getType(uri)?.startsWith("image/") != true)
                    ) throw ClipboardImageError("empty")
                    // Open while the clipboard's temporary read grant is still valid.
                    val source = contentResolver.openInputStream(uri) ?: throw ClipboardImageError("empty")
                    imageWorker.execute {
                        imageResult(result) { result.success(source.use(::encodeClipboardPng)) }
                    }
                }
                "write" -> {
                    val bytes = call.arguments as? ByteArray ?: throw ClipboardImageError("invalid")
                    if (bytes.size !in 33..maxClipboardImage) throw ClipboardImageError("size")
                    imageWorker.execute {
                        imageResult(result) {
                            val bounds = imageBounds(bytes)
                            if (bounds.outMimeType != "image/png") throw ClipboardImageError("invalid")
                            val folder = File(cacheDir, "clipboard-images").apply { mkdirs() }
                            val file = File(folder, "${UUID.randomUUID()}.png")
                            try {
                                file.writeBytes(bytes)
                            } catch (error: IOException) {
                                file.delete()
                                throw error
                            }
                            runOnUiThread {
                                imageResult(result) {
                                    try {
                                        if (!hasWindowFocus()) throw ClipboardImageError("unavailable")
                                        val uri = FileProvider.getUriForFile(this, "$packageName.clipboard", file)
                                        clipboard.setPrimaryClip(ClipData.newUri(contentResolver, "Imagen de PC Controller", uri))
                                    } catch (error: RuntimeException) {
                                        file.delete()
                                        throw error
                                    }
                                    imageWorker.execute {
                                        folder.listFiles()?.filter { it != file }
                                            ?.sortedByDescending { it.lastModified() }
                                            ?.drop(2)?.forEach { it.delete() }
                                    }
                                    result.success(null)
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (error: ClipboardImageError) {
            result.error(error.code, null, null)
        } catch (_: Exception) {
            result.error("unavailable", null, null)
        }
    }
}

private inline fun imageResult(result: MethodChannel.Result, action: () -> Unit) {
    try {
        action()
    } catch (error: ClipboardImageError) {
        result.error(error.code, null, null)
    } catch (_: Exception) {
        result.error("unavailable", null, null)
    }
}

private fun imageBounds(bytes: ByteArray): BitmapFactory.Options {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw ClipboardImageError("invalid")
    if (bounds.outWidth > 8192 || bounds.outHeight > 8192 ||
        bounds.outWidth.toLong() * bounds.outHeight > 12_000_000
    ) throw ClipboardImageError("size")
    return bounds
}

private fun encodeClipboardPng(source: InputStream): ByteArray {
    val original = ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val count = source.read(buffer)
        if (count < 0) break
        if (original.size() + count > maxClipboardImage) throw ClipboardImageError("size")
        original.write(buffer, 0, count)
    }
    val bytes = original.toByteArray()
    if (imageBounds(bytes).outMimeType == "image/png") return bytes
    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        ?: throw ClipboardImageError("invalid")
    val png = object : ByteArrayOutputStream() {
        override fun write(bytes: ByteArray, offset: Int, length: Int) {
            if (size() + length > maxClipboardImage) throw ClipboardImageError("size")
            super.write(bytes, offset, length)
        }
    }
    try {
        if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, png)) throw ClipboardImageError("invalid")
        return png.toByteArray()
    } finally {
        bitmap.recycle()
    }
}
