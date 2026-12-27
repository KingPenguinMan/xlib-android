package dev.bookisle.bookisle

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.*
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Bundle
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.content.ContentValues
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.security.KeyStore
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private val records = ConcurrentHashMap<String, JSONObject>()
        private val activeWorkers = ConcurrentHashMap.newKeySet<String>()
        private val activeDownloadSpecs = ConcurrentHashMap<String, PendingDownload>()
        private var restored = false
        private const val CHANNEL = "dev.bookisle/native"
        private const val DOWNLOAD_NOTIF_CHANNEL = "bookisle_downloads"
        private const val PICK_DIRECTORY = 1441
        private const val REQUEST_STORAGE_PERMISSION = 1442
        private const val PICK_BOOK_FILE = 1443
        private const val PICK_FONT_FILE = 1444
        private const val WEREAD_KEY_ALIAS = "bookisle_weread_session"
        private const val ZLIB_KEY_ALIAS = "bookisle_zlib_session"
    }
    private data class PendingDownload(
        val id: String,
        val url: String,
        val fileName: String,
        val headers: Map<*, *>?
    )
    private data class ContentRangeInfo(
        val start: Long?,
        val end: Long?,
        val total: Long?
    )
    private val executor = Executors.newCachedThreadPool()
    private lateinit var prefs: android.content.SharedPreferences
    @Volatile private var customProxySpec: String = ""
    private val pendingStorageDownloads = mutableListOf<PendingDownload>()
    private var storagePermissionRequestInFlight = false
    private var pendingDirectory: MethodChannel.Result? = null
    private var pendingBookFile: MethodChannel.Result? = null
    private var pendingFontFile: MethodChannel.Result? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        prefs = getSharedPreferences("bookisle", MODE_PRIVATE)
        customProxySpec = prefs.getString("customProxySpec", "") ?: ""
        loadRecords()
    }
    override fun onDestroy() {
        if (isFinishing && !isChangingConfigurations) {
            executor.shutdown()
        }
        super.onDestroy()
    }
    private fun readSystemProxy(): String? {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                val proxy = cm?.defaultProxy
                val host = proxy?.host?.trim()
                val port = proxy?.port ?: -1
                if (!host.isNullOrEmpty() && port in 1..65535) {
                    return if (host.contains(":")) "[$host]:$port" else "$host:$port"
                }
            }
        } catch (_: Exception) { }
        val propHost = System.getProperty("http.proxyHost")?.trim()
        val propPort = System.getProperty("http.proxyPort")?.trim()?.toIntOrNull() ?: -1
        if (!propHost.isNullOrEmpty() && propPort in 1..65535) {
            return if (propHost.contains(":")) "[$propHost]:$propPort" else "$propHost:$propPort"
        }
        return null
    }
    private fun openHttpConnection(url: URL): HttpURLConnection {
        val spec = customProxySpec.trim()
        if (spec == "DIRECT") {
            return url.openConnection(Proxy.NO_PROXY) as HttpURLConnection
        }
        if (spec.isNotEmpty()) {
            val sep = spec.lastIndexOf(':')
            if (sep > 0) {
                val host = spec.substring(0, sep).removePrefix("[").removeSuffix("]")
                val port = spec.substring(sep + 1).toIntOrNull()
                if (host.isNotEmpty() && port != null && port in 1..65535) {
                    val proxy = Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(host, port))
                    return url.openConnection(proxy) as HttpURLConnection
                }
            }
        }
        return url.openConnection() as HttpURLConnection
    }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "appVersion" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "loadSettings" -> result.success(prefs.getString("settings", "{}"))
                "saveSettings" -> { prefs.edit().putString("settings", call.arguments as? String ?: "{}").apply(); result.success(null) }
                "loadSession" -> result.success(readZlibSession())
                "saveSession" -> { writeZlibSession(call.arguments as? String); result.success(null) }
                "systemProxy" -> result.success(readSystemProxy())
                "setCustomProxy" -> {
                    val spec = (call.arguments as? String ?: "").trim()
                    customProxySpec = spec
                    prefs.edit().putString("customProxySpec", spec).apply()
                    result.success(null)
                }
                "chooseDirectory" -> chooseDirectory(result)
                "resetDirectory" -> { prefs.edit().remove("directory").remove("directoryLabel").apply(); result.success(null) }
                "directoryLabel" -> result.success(directoryLabel())
                "listDownloads" -> result.success(snapshotDownloadsJson())
                "download" -> startDownload(call.arguments as Map<*, *>, result)
                "cancelDownload" -> { cancelDownload(call.arguments as? String ?: ""); result.success(null) }
                "pauseDownload" -> { setDownloadState(call.arguments as? String ?: "", "paused"); result.success(null) }
                "resumeDownload" -> { resumeDownload(call.arguments as? String ?: ""); result.success(null) }
                "readerCache" -> {
                    val dir = File(cacheDir,"read-preview")
                    dir.mkdirs()
                    dir.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86400000L }?.forEach { it.delete() }
                    result.success(dir.absolutePath)
                }
                "openPreview" -> {
                    val args = call.arguments as Map<*, *>
                    startActivity(Intent(this, BookReaderActivity::class.java).apply {
                        for (key in listOf("path","title","format")) putExtra(key,args[key] as? String)
                    })
                    result.success(null)
                }
                "fileAvailable" -> {
                    val uri = Uri.parse(call.arguments as? String ?: "")
                    result.success(try { contentResolver.openFileDescriptor(uri, "r")?.use { true } ?: false } catch (_: Exception) { false })
                }
                "openFile" -> openFile(call.arguments as Map<*, *>, result)
                "updateDir" -> result.success(File(cacheDir, "updates").apply { mkdirs() }.absolutePath)
                "coverCacheDir" -> result.success(File(cacheDir, "cover_cache").apply { mkdirs() }.absolutePath)
                "installApk" -> installApk(call.arguments as? String ?: "", result)
                "shareFile" -> shareFile(call.arguments as Map<*, *>, result)
                "removeRecord" -> {
                    val args = call.arguments
                    if (args is Map<*, *>) removeRecord(args["id"] as? String ?: "", args["deleteFile"] as? Boolean == true)
                    else removeRecord(args as? String ?: "", false)
                    result.success(null)
                }
                "openUrl" -> openUrl(call.arguments as? String ?: "", result)
                "openWeread" -> openWeread(call.arguments as? String ?: "", result)
                "saveImageToGallery" -> {
                    val args = call.arguments as? Map<*, *>
                    val bytes = args?.get("bytes") as? ByteArray
                    val fileName = (args?.get("fileName") as? String ?: "xlib_donate_qr.png").trim()
                    saveImageToGallery(bytes, fileName, result)
                }
                "openWechatScan" -> openWechatScan(result)
                "readWereadSession" -> result.success(readWereadSession())
                "writeWereadSession" -> { writeWereadSession(call.arguments as? String ?: ""); result.success(null) }
                "deleteWereadSession" -> { prefs.edit().remove("wereadSession").apply(); result.success(null) }
                "fontDir" -> result.success(File(filesDir, "fonts").apply { mkdirs() }.absolutePath)
                "filesDir" -> result.success(filesDir.absolutePath)
                "httpGet" -> {
                    val url = call.arguments as? String ?: ""
                    executor.execute {
                        var conn: HttpURLConnection? = null
                        val payload: ByteArray? = try {
                            val next = openHttpConnection(URL(url))
                            conn = next
                            next.connectTimeout = 5000
                            next.readTimeout = 8000
                            next.setRequestProperty("User-Agent", "xlib-android")
                            next.instanceFollowRedirects = true
                            val code = next.responseCode
                            android.util.Log.d("httpGet", "url=$url code=$code")
                            if (code == 200) {
                                val bytes = next.inputStream.readBytes()
                                android.util.Log.d("httpGet", "ok len=${bytes.size}")
                                bytes
                            } else {
                                null
                            }
                        } catch (e: Exception) {
                            android.util.Log.w("httpGet", "fail url=$url : ${e.javaClass.simpleName} ${e.message}")
                            null
                        } finally {
                            conn?.disconnect()
                        }
                        runOnUiThread { result.success(payload) }
                    }
                }
                "pickBookFile" -> pickBookFile(result)
                "pickFontFile" -> pickFontFile(result)
                else -> result.notImplemented()
            }
        }
    }
    // 打开外部链接（网页，或微信读书的 weread:// 深链）。
    // 没装对应应用时返回错误而不是崩溃，交给 Dart 侧回退到网页版。
    private fun openUrl(url: String, result: MethodChannel.Result) {
        if (url.isEmpty()) { result.error("EMPTY", "链接为空", null); return }
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            result.success(null)
        } catch (_: android.content.ActivityNotFoundException) {
            result.error("NO_APP", "没有可以打开这个链接的应用", null)
        }
    }

    // 直接用微信读书 App（com.tencent.weread）打开深链，不经过系统选择器、
    // 不会被浏览器抢走。返回是否成功（没装微信读书返回 false）。
    private fun openWeread(url: String, result: MethodChannel.Result) {
        if (url.isEmpty()) { result.success(false); return }
        try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                setPackage("com.tencent.weread")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    // 保存图片到系统相册（Pictures/xlib），无需额外权限（Android 10+ 走 MediaStore）。
    private fun saveImageToGallery(bytes: ByteArray?, fileName: String, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty()) {
            result.success(false)
            return
        }
        executor.execute {
            val ok = try {
                val safeName = fileName.ifEmpty { "xlib_donate_qr.png" }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, safeName)
                        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/xlib")
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                    if (uri != null) {
                        contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                        val done = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                        contentResolver.update(uri, done, null, null)
                        true
                    } else {
                        false
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val dir = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                        "xlib"
                    ).apply { mkdirs() }
                    val out = File(dir, safeName)
                    FileOutputStream(out).use { it.write(bytes) }
                    android.media.MediaScannerConnection.scanFile(
                        applicationContext,
                        arrayOf(out.absolutePath),
                        arrayOf("image/png"),
                        null
                    )
                    true
                }
            } catch (e: Exception) {
                android.util.Log.w("saveImageToGallery", "fail: ${e.message}")
                false
            }
            runOnUiThread { result.success(ok) }
        }
    }

    // 直接唤起微信扫一扫；若系统/微信版本拦截快捷入口则退回打开微信主界面。
    private fun openWechatScan(result: MethodChannel.Result) {
        try {
            val scanIntent = Intent().apply {
                component = ComponentName("com.tencent.mm", "com.tencent.mm.ui.LauncherUI")
                putExtra("LauncherUI.From.Scaner.Shortcut", true)
                action = Intent.ACTION_VIEW
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
            startActivity(scanIntent)
            result.success(true)
            return
        } catch (_: Exception) {
            // 退回直接启动微信
        }
        try {
            val launch = packageManager.getLaunchIntentForPackage("com.tencent.mm")
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(launch)
                result.success(true)
                return
            }
        } catch (_: Exception) {}
        result.success(false)
    }

    private fun partDir(): File = File(cacheDir, "download_parts").apply { mkdirs() }
    private fun partFileFor(id: String): File {
        val safe = id.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        return File(partDir(), "$safe.part")
    }
    private fun deletePartFile(id: String) {
        runCatching { partFileFor(id).delete() }
    }
    private fun formatBytesBrief(bytes: Long): String = when {
        bytes < 1024L -> "$bytes B"
        bytes < 1024L * 1024L -> "${bytes / 1024L} KB"
        else -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
    }
    private fun parseContentRange(header: String?): ContentRangeInfo? {
        if (header.isNullOrBlank()) return null
        val match = Regex("""bytes\s+(?:(\d+)-(\d+)|\*)/(\d+|\*)""", RegexOption.IGNORE_CASE)
            .find(header.trim()) ?: return null
        val start = match.groupValues[1].toLongOrNull()
        val end = match.groupValues[2].toLongOrNull()
        val total = match.groupValues[3].toLongOrNull()
        return ContentRangeInfo(start, end, total)
    }
    private fun canPostNotifications(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    private fun ensureDownloadNotificationChannel(nm: NotificationManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            nm.getNotificationChannel(DOWNLOAD_NOTIF_CHANNEL) == null
        ) {
            val channel = NotificationChannel(
                DOWNLOAD_NOTIF_CHANNEL,
                "图书下载进度",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "显示电子书断点下载进度与完成通知"
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }
    private fun notifIdFor(id: String): Int = (id.hashCode() and 0x7fffffff).coerceAtLeast(1000)
    private fun notifyDownload(
        id: String,
        title: String,
        text: String,
        received: Long = 0L,
        total: Long = 0L,
        ongoing: Boolean = false,
        done: Boolean = false,
        failed: Boolean = false,
    ) {
        if (!canPostNotifications()) return
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            ensureDownloadNotificationChannel(nm)
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val contentIntent = launchIntent?.let { PendingIntent.getActivity(this, notifIdFor(id), it, piFlags) }
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, DOWNLOAD_NOTIF_CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val icon = when {
                done -> android.R.drawable.stat_sys_download_done
                failed -> android.R.drawable.stat_notify_error
                else -> android.R.drawable.stat_sys_download
            }
            builder.setSmallIcon(icon)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(ongoing)
                .setOnlyAlertOnce(true)
                .setAutoCancel(!ongoing)
            if (contentIntent != null) builder.setContentIntent(contentIntent)
            if (ongoing) {
                if (total > 0L) {
                    val pct = ((received * 100L) / total).toInt().coerceIn(0, 100)
                    builder.setProgress(100, pct, false)
                } else {
                    builder.setProgress(0, 0, true)
                }
            } else {
                builder.setProgress(0, 0, false)
            }
            nm.notify(notifIdFor(id), builder.build())
        } catch (_: Exception) {
        }
    }
    private fun cancelDownloadNotification(id: String) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.cancel(notifIdFor(id))
        } catch (_: Exception) {
        }
    }

    private fun loadRecords() = synchronized(records) {
        if (restored) return
        val saved = runCatching { JSONArray(prefs.getString("downloads", "[]")) }.getOrElse { JSONArray() }
        for (i in 0 until saved.length()) {
            val record = saved.optJSONObject(i) ?: continue
            val id = record.optString("id")
            if (record.optString("status") in listOf("queued", "running", "paused")) {
                val partialBytes = partFileFor(id).takeIf { it.isFile }?.length() ?: 0L
                record.put("status", "failed")
                record.put("received", partialBytes)
                record.put(
                    "error",
                    if (partialBytes > 0L)
                        "上次下载中断（已保留 ${formatBytesBrief(partialBytes)}），点重试可断点续传"
                    else
                        "上次下载被中断，点击重试可重新获取文件",
                )
            }
            records[id] = record
        }
        // Previous versions appended a failed row on every retry. Keep only
        // the newest failure per book, and preserve all completed files.
        val failures = records.values.filter { it.optString("status") == "failed" }
            .groupBy { it.optJSONObject("book")?.optString("id").orEmpty() }
        for ((bookId, rows) in failures) {
            if (bookId.isBlank()) continue
            rows.sortedByDescending { it.optLong("created") }.drop(1)
                .forEach { stale ->
                    val staleId = stale.getString("id")
                    records.remove(staleId)
                    deletePartFile(staleId)
                }
        }
        // Clean up any orphaned .part files not referenced by any active/failed record.
        val validPartNames = records.keys.map { partFileFor(it).name }.toSet()
        partDir().listFiles()?.forEach { file ->
            if (file.name !in validPartNames) runCatching { file.delete() }
        }
        restored = true
        saveRecordsLocked()
    }
    private fun saveRecordsLocked() {
        prefs.edit().putString("downloads", JSONArray(records.values.toList()).toString()).apply()
    }
    private fun saveRecords() = synchronized(records) { saveRecordsLocked() }
    private fun snapshotDownloadsJson(): String = synchronized(records) {
        JSONArray(records.values.toList()).toString()
    }
    private fun updateRecord(id: String, save: Boolean = true, block: JSONObject.() -> Unit): Boolean = synchronized(records) {
        val record = records[id] ?: return false
        record.apply(block)
        if (save) saveRecordsLocked()
        true
    }
    private fun recordStatus(id: String): String? = synchronized(records) { records[id]?.optString("status") }
    private fun recordString(id: String, key: String): String = synchronized(records) { records[id]?.optString(key) ?: "" }
    private fun recordLong(id: String, key: String): Long = synchronized(records) { records[id]?.optLong(key) ?: 0L }
    private fun deleteCreatedUri(uri: Uri?) {
        if (uri == null) return
        try {
            if (uri.authority == MediaStore.AUTHORITY) contentResolver.delete(uri, null, null)
            else DocumentsContract.deleteDocument(contentResolver, uri)
        } catch (_: Exception) {
            runCatching { contentResolver.delete(uri, null, null) }
        }
    }
    private fun directoryLabel(): String = prefs.getString("directoryLabel", null)
        ?: "Download/Books"
    private fun directoryUri(): Uri? = prefs.getString("directory", null)?.let { Uri.parse(it) }
    private fun chooseDirectory(result: MethodChannel.Result) { pendingDirectory = result; startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply { addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) }, PICK_DIRECTORY) }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) { super.onActivityResult(requestCode, resultCode, data); if (requestCode == PICK_BOOK_FILE) { handleBookFile(resultCode, data); return }; if (requestCode == PICK_FONT_FILE) { handleFontFile(resultCode, data); return }; if (requestCode != PICK_DIRECTORY) return; val callback = pendingDirectory; pendingDirectory = null; if (resultCode != Activity.RESULT_OK || data?.data == null) { callback?.success(null); return }; val uri = data.data!!; try { contentResolver.takePersistableUriPermission(uri, data.flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)) } catch (_: Exception) {}; val label = queryTreeName(uri) ?: "自定义下载目录"; prefs.edit().putString("directory", uri.toString()).putString("directoryLabel", label).apply(); callback?.success(mapOf("uri" to uri.toString(), "label" to label)) }
    private fun queryTreeName(uri: Uri): String? = try { contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } } catch (_: Exception) { null }
    private fun launchDownloadWorker(task: PendingDownload) {
        activeDownloadSpecs[task.id] = task
        if (!activeWorkers.add(task.id)) return
        executor.execute {
            try {
                performDownload(task.id, task.url, task.fileName, task.headers)
            } finally {
                activeWorkers.remove(task.id)
                if (recordStatus(task.id) in setOf(null, "complete", "cancelled", "failed")) {
                    activeDownloadSpecs.remove(task.id)
                }
            }
        }
    }
    private fun startDownload(args: Map<*, *>, result: MethodChannel.Result) {
        val bookJson = JSONObject(args["book"] as? String ?: "{}")
        val bookId = bookJson.optString("id")
        val title = args["title"] as? String ?: "图书"
        val fileName = args["fileName"] as? String ?: "book.bin"
        val url = args["url"] as? String ?: ""
        val id = synchronized(records) {
            val matching = records.values.filter {
                bookId.isNotBlank() && it.optJSONObject("book")?.optString("id") == bookId
            }
            if (matching.any { it.optString("status") in setOf("queued", "running", "paused") }) {
                null
            } else {
                val retry = matching.firstOrNull { it.optString("status") == "failed" }
                val nextId = retry?.getString("id") ?: UUID.randomUUID().toString()
                val existingBytes = partFileFor(nextId).takeIf { it.isFile }?.length() ?: 0L
                val prevTotal = if (existingBytes > 0L) retry?.optLong("total", 0L) ?: 0L else 0L
                val prevEtag = if (existingBytes > 0L) retry?.optString("etag", "") ?: "" else ""
                val prevLastMod = if (existingBytes > 0L) retry?.optString("lastModified", "") ?: "" else ""
                val obj = JSONObject().apply {
                    put("id", nextId); put("title", title); put("status", "queued"); put("uri", "")
                    put("error", ""); put("fileName", fileName)
                    put("received", existingBytes); put("total", prevTotal)
                    put("etag", prevEtag); put("lastModified", prevLastMod)
                    put("origin", args["origin"]); put("created", System.currentTimeMillis())
                    put("book", bookJson); put("path", "")
                }
                records[nextId] = obj
                saveRecordsLocked()
                nextId
            }
        }
        if (id == null) {
            result.error("already_downloading", "这本书已经在下载队列中", null)
            return
        }
        result.success(null)
        val pending = PendingDownload(id, url, fileName, args["headers"] as? Map<*, *>)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            pendingStorageDownloads.add(pending)
            if (!storagePermissionRequestInFlight) {
                storagePermissionRequestInFlight = true
                requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_STORAGE_PERMISSION)
            }
        } else {
            launchDownloadWorker(pending)
        }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_STORAGE_PERMISSION) return
        storagePermissionRequestInFlight = false
        val queued = pendingStorageDownloads.toList()
        pendingStorageDownloads.clear()
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            queued.forEach { task -> launchDownloadWorker(task) }
        } else {
            synchronized(records) {
                queued.forEach { task ->
                    records[task.id]?.apply { put("status", "failed"); put("error", "需要允许存储权限才能保存到 Download/Books") }
                }
                saveRecordsLocked()
            }
        }
    }
    private fun cancelDownload(id: String) {
        synchronized(records) {
            records.remove(id)
            saveRecordsLocked()
        }
        activeDownloadSpecs.remove(id)
        deletePartFile(id)
        cancelDownloadNotification(id)
    }
    private fun setDownloadState(id: String, state: String) {
        updateRecord(id) { put("status", state) }
    }
    private fun resumeDownload(id: String) {
        if (!updateRecord(id) { put("status", "running"); put("error", "") }) return
        val spec = activeDownloadSpecs[id]
        if (spec != null && !activeWorkers.contains(id)) {
            launchDownloadWorker(spec)
        }
    }

    private fun finalizePartFile(id: String, partFile: File, fileName: String, totalBytes: Long) {
        var createdUri: Uri? = null
        val title = recordString(id, "title").ifEmpty { fileName }
        try {
            val tree = directoryUri()
            var outputUri: Uri? = null
            var local: File? = null
            if (tree != null) {
                // 建文件前先删同名，避免 SAF 自动改名成「xxx (1).epub」。
                try {
                    val treeDocId = DocumentsContract.getTreeDocumentId(tree)
                    val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, treeDocId)
                    contentResolver.query(
                        children,
                        arrayOf(
                            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        ),
                        null, null, null,
                    )?.use { cursor ->
                        while (cursor.moveToNext()) {
                            val docId = cursor.getString(0) ?: continue
                            val name = cursor.getString(1) ?: continue
                            if (name == fileName) {
                                try {
                                    DocumentsContract.deleteDocument(
                                        contentResolver,
                                        DocumentsContract.buildDocumentUriUsingTree(tree, docId),
                                    )
                                } catch (_: Exception) {
                                }
                            }
                        }
                    }
                } catch (_: Exception) {
                }
                outputUri = try {
                    val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                    DocumentsContract.createDocument(contentResolver, parent, mime(fileName), fileName)
                } catch (_: IllegalArgumentException) {
                    null
                } catch (_: SecurityException) {
                    null
                }
            }
            if (tree != null && outputUri == null) {
                throw IllegalStateException("无法写入已选目录，请在侧边栏重新选择下载目录")
            }
            if (outputUri == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime(fileName))
                    put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Books")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                outputUri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: throw IllegalStateException("无法创建 Download/Books 文件")
                createdUri = outputUri
                updateRecord(id, save = false) { put("displayPath", "Download/Books/$fileName") }
            }
            if (outputUri == null) {
                val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Books")
                dir.mkdirs()
                val original = File(dir, fileName)
                var target = original
                var suffix = 1
                while (!target.createNewFile()) {
                    target = File(dir, "${original.nameWithoutExtension} (${suffix++}).${original.extension}")
                }
                local = target
                updateRecord(id, save = false) {
                    put("fileName", target.name)
                    put("path", local.absolutePath)
                }
                outputUri = FileProvider.getUriForFile(this, "$packageName.fileprovider", local)
                createdUri = outputUri
            }
            if (createdUri == null) createdUri = outputUri
            val out = if (local != null) FileOutputStream(local)
            else contentResolver.openOutputStream(outputUri!!) ?: throw IllegalStateException("无法打开下载目录")
            FileInputStream(partFile).use { input ->
                out.use { output ->
                    val buf = ByteArray(256 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        output.write(buf, 0, n)
                    }
                    output.flush()
                }
            }
            val finalUri = outputUri ?: throw IllegalStateException("下载文件位置不可用")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && finalUri.authority == MediaStore.AUTHORITY) {
                contentResolver.update(finalUri, ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }, null, null)
            }
            val stagedSize = partFile.length()
            deletePartFile(id)
            val finalSize = if (totalBytes > 0L) totalBytes else stagedSize
            updateRecord(id) {
                put("received", finalSize)
                put("total", if (totalBytes > 0L) totalBytes else finalSize)
                put("status", "complete")
                put("error", "")
                put("uri", finalUri.toString())
            }
            notifyDownload(
                id,
                title,
                "下载完成（${formatBytesBrief(finalSize)}）",
                finalSize,
                finalSize,
                ongoing = false,
                done = true,
            )
        } catch (e: Exception) {
            deleteCreatedUri(createdUri)
            recordString(id, "path").takeIf { it.isNotEmpty() }?.let { runCatching { File(it).delete() } }
            throw e
        }
    }

    private fun performDownload(id: String, urlString: String, fileName: String, rawHeaders: Map<*, *>?) {
        val partFile = partFileFor(id)
        val maxRetries = 5
        val retryDelays = listOf(3, 6, 10, 15, 20)
        var attempt = 0
        var rangeFallbackTried = false

        while (true) {
            val initialStatus = recordStatus(id)
            if (initialStatus == null || initialStatus == "cancelled") {
                deletePartFile(id)
                cancelDownloadNotification(id)
                return
            }
            val title = recordString(id, "title").ifEmpty { fileName }
            if (initialStatus == "paused") {
                val cached = if (partFile.isFile) partFile.length() else 0L
                val savedTotal = recordLong(id, "total")
                notifyDownload(
                    id,
                    title,
                    "已暂停 · 已下载 ${formatBytesBrief(cached)}",
                    cached,
                    savedTotal,
                    ongoing = false,
                )
                while (recordStatus(id) == "paused") {
                    try {
                        Thread.sleep(250)
                    } catch (_: InterruptedException) {
                        return
                    }
                }
                continue
            }

            val existingBefore = if (partFile.isFile) partFile.length() else 0L
            val savedTotalBefore = recordLong(id, "total")
            if (savedTotalBefore > 0L && existingBefore == savedTotalBefore) {
                try {
                    finalizePartFile(id, partFile, fileName, savedTotalBefore)
                    return
                } catch (e: Exception) {
                    updateRecord(id) {
                        put("status", "failed")
                        put("error", e.message ?: "保存文件失败，请检查存储目录后重试")
                    }
                    notifyDownload(id, title, "保存文件失败", ongoing = false, failed = true)
                    return
                }
            }

            if (!updateRecord(id) {
                    put("status", "running")
                    put("error", "")
                    put("received", existingBefore)
                }
            ) return

            var connection: HttpURLConnection? = null
            var pausedByUser = false
            try {
                val origin = Uri.parse(recordString(id, "origin"))
                val savedEtag = recordString(id, "etag")
                val savedLastMod = recordString(id, "lastModified")
                var targetUrl = Uri.parse(urlString)
                var redirectCount = 0
                while (true) {
                    require(targetUrl.scheme == "https" && !targetUrl.host.isNullOrBlank() && targetUrl.userInfo == null) { "下载地址无效" }
                    val next = openHttpConnection(URL(targetUrl.toString()))
                    connection = next
                    next.connectTimeout = 15000
                    next.readTimeout = 45000
                    next.instanceFollowRedirects = false
                    next.useCaches = false
                    next.setRequestProperty("Accept-Encoding", "identity")
                    if (existingBefore > 0L && !rangeFallbackTried) {
                        next.setRequestProperty("Range", "bytes=$existingBefore-")
                        val validator = savedEtag.ifEmpty { savedLastMod }
                        if (validator.isNotEmpty()) {
                            next.setRequestProperty("If-Range", validator)
                        }
                    }
                    rawHeaders?.forEach { (k, v) ->
                        if (v != null && k != null &&
                            (targetUrl.authority == origin.authority || k.toString().equals("User-Agent", true))
                        ) {
                            next.setRequestProperty(k.toString(), v.toString())
                        }
                    }
                    val code = next.responseCode
                    if (code !in listOf(301, 302, 303, 307, 308)) break
                    require(++redirectCount <= 5) { "下载地址跳转过多" }
                    val location = requireNotNull(next.getHeaderField("Location")) { "重定向地址缺失" }
                    targetUrl = Uri.parse(URL(next.url, location).toString())
                    next.disconnect()
                }

                val conn = requireNotNull(connection)
                val code = conn.responseCode

                if (code == 416) {
                    val range = parseContentRange(conn.getHeaderField("Content-Range"))
                    conn.disconnect()
                    if (range?.total != null && range.total > 0L && existingBefore == range.total) {
                        finalizePartFile(id, partFile, fileName, range.total)
                        return
                    }
                    deletePartFile(id)
                    rangeFallbackTried = true
                    updateRecord(id) {
                        put("received", 0L)
                        put("etag", "")
                        put("lastModified", "")
                    }
                    continue
                }

                if (code !in 200..299) {
                    throw IllegalStateException("HTTP $code：下载链接不可用，请重新获取链接或切换线路")
                }

                val etag = conn.getHeaderField("ETag")?.trim() ?: ""
                val lastMod = conn.getHeaderField("Last-Modified")?.trim() ?: ""
                val contentLength = conn.contentLengthLong
                var appendMode = false
                var startOffset = 0L
                var total = 0L

                if (code == 206 && existingBefore > 0L) {
                    val range = parseContentRange(conn.getHeaderField("Content-Range"))
                    if (range?.start == existingBefore) {
                        appendMode = true
                        startOffset = existingBefore
                        total = range.total
                            ?: if (contentLength > 0L) existingBefore + contentLength else savedTotalBefore
                    } else if (range?.start == 0L) {
                        appendMode = false
                        startOffset = 0L
                        total = range.total ?: if (contentLength > 0L) contentLength else 0L
                    } else {
                        // Unexpected range start; restart cleanly from 0 on next loop.
                        conn.disconnect()
                        deletePartFile(id)
                        rangeFallbackTried = true
                        continue
                    }
                } else {
                    // Server returned 200 OK (does not support Range or file changed).
                    appendMode = false
                    startOffset = 0L
                    total = if (contentLength > 0L) contentLength else 0L
                }

                updateRecord(id) {
                    put("received", startOffset)
                    if (total > 0L) put("total", total)
                    if (etag.isNotEmpty()) put("etag", etag)
                    if (lastMod.isNotEmpty()) put("lastModified", lastMod)
                }

                var received = startOffset
                var lastSaved = System.currentTimeMillis()
                var lastNotif = 0L
                notifyDownload(
                    id,
                    title,
                    if (appendMode) "正在断点续传（已下 ${formatBytesBrief(received)}）" else "正在下载…",
                    received,
                    total,
                    ongoing = true,
                )

                conn.inputStream.use { input ->
                    FileOutputStream(partFile, appendMode).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val st = recordStatus(id)
                            if (st == null || st == "cancelled") {
                                throw InterruptedException("cancelled")
                            }
                            if (st == "paused") {
                                output.flush()
                                pausedByUser = true
                                break
                            }
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            received += count
                            val now = System.currentTimeMillis()
                            if (received - recordLong(id, "received") >= 256 * 1024 || now - lastSaved >= 800) {
                                updateRecord(id) { put("received", received) }
                                lastSaved = now
                            }
                            if (now - lastNotif >= 1000) {
                                val label = if (total > 0L) {
                                    val pct = ((received * 100L) / total).toInt().coerceIn(0, 100)
                                    "正在下载 $pct%（${formatBytesBrief(received)} / ${formatBytesBrief(total)}）"
                                } else {
                                    "正在下载 ${formatBytesBrief(received)}"
                                }
                                notifyDownload(id, title, label, received, total, ongoing = true)
                                lastNotif = now
                            }
                        }
                        output.flush()
                    }
                }

                if (pausedByUser) {
                    updateRecord(id) { put("received", received) }
                    connection?.disconnect()
                    connection = null
                    continue
                }

                if (received == 0L) throw java.io.EOFException("下载文件为空")
                if (total > 0L && received < total) {
                    throw java.io.EOFException("下载中断，已缓存 ${formatBytesBrief(received)}")
                }
                if (total > 0L && received > total) {
                    deletePartFile(id)
                    throw java.io.EOFException("文件大小异常，请重新下载")
                }

                finalizePartFile(id, partFile, fileName, if (total > 0L) total else received)
                return
            } catch (e: InterruptedException) {
                deletePartFile(id)
                cancelDownloadNotification(id)
                updateRecord(id) { put("status", "cancelled"); put("error", "已取消") }
                return
            } catch (e: Exception) {
                connection?.disconnect()
                connection = null
                val st = recordStatus(id)
                if (st == null || st == "cancelled") {
                    deletePartFile(id)
                    cancelDownloadNotification(id)
                    return
                }
                val currentCached = if (partFile.isFile) partFile.length() else 0L
                val madeProgress = currentCached - existingBefore >= 64 * 1024
                if (madeProgress) {
                    // Reset retry counter whenever meaningful bytes were received before disconnect.
                    attempt = 0
                }
                val isRetryable = e is java.net.SocketException ||
                    e is java.net.SocketTimeoutException ||
                    e is java.net.UnknownHostException ||
                    e is java.io.EOFException ||
                    e is javax.net.ssl.SSLException ||
                    e is java.io.InterruptedIOException ||
                    e is IOException
                if (isRetryable && attempt < maxRetries) {
                    attempt++
                    val waitSec = retryDelays[(attempt - 1).coerceAtMost(retryDelays.lastIndex)]
                    val cachedHint = if (currentCached > 0L) "，已保留 ${formatBytesBrief(currentCached)}" else ""
                    val msg = "网络中断，${waitSec} 秒后断点续传（$attempt/$maxRetries$cachedHint）"
                    updateRecord(id) {
                        put("error", msg)
                        put("received", currentCached)
                    }
                    notifyDownload(id, title, msg, currentCached, recordLong(id, "total"), ongoing = true)
                    var remainingTicks = waitSec * 4
                    while (remainingTicks > 0) {
                        val cur = recordStatus(id)
                        if (cur == null || cur == "cancelled") {
                            deletePartFile(id)
                            cancelDownloadNotification(id)
                            return
                        }
                        try {
                            Thread.sleep(250)
                        } catch (_: InterruptedException) {
                            return
                        }
                        if (cur != "paused") remainingTicks--
                    }
                    continue
                } else {
                    val savedHint = if (currentCached > 0L) "（已保留 ${formatBytesBrief(currentCached)}，点重试可断点续传）" else "；可点重试重新获取链接，或在侧边栏检测线路"
                    val errText = "${e.message ?: "下载失败"}$savedHint"
                    updateRecord(id) {
                        put("status", "failed")
                        put("received", currentCached)
                        put("error", errText)
                    }
                    notifyDownload(
                        id,
                        title,
                        if (currentCached > 0L) "下载中断，已保留 ${formatBytesBrief(currentCached)}" else "下载失败",
                        currentCached,
                        recordLong(id, "total"),
                        ongoing = false,
                        failed = true,
                    )
                    return
                }
            } finally {
                connection?.disconnect()
            }
        }
    }
    private fun mime(file: String): String {
        val ext = file.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }
    private fun removeRecord(id: String, deleteFile: Boolean) {
        val (path, rawUri) = synchronized(records) {
            val record = records.remove(id)
            saveRecordsLocked()
            Pair(record?.optString("path") ?: "", record?.optString("uri") ?: "")
        }
        activeDownloadSpecs.remove(id)
        deletePartFile(id)
        cancelDownloadNotification(id)
        if (deleteFile) {
            try {
                if (path.isNotEmpty()) File(path).delete()
                else if (rawUri.isNotEmpty()) deleteCreatedUri(Uri.parse(rawUri))
            } catch (_: Exception) { }
        }
    }
    // 调起系统安装界面；返回 false 表示需要先允许「安装未知应用」。
    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.exists()) {
                result.error("missing", "安装包不存在，请重新下载", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                val intent = Intent(
                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                )
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                result.success(false)
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("install", e.message ?: "无法调起安装", null)
        }
    }

    private fun openFile(args: Map<*, *>, result: MethodChannel.Result) {
        val uri = Uri.parse(args["uri"] as? String ?: "")
        val type = mime(args["fileName"] as? String ?: "")
        try {
            startActivity(Intent.createChooser(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, type); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, "打开图书"))
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            try {
                startActivity(Intent.createChooser(Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/octet-stream"); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }, "选择应用打开"))
                result.success(null)
            } catch (_: Exception) {
                result.error("NO_READER", "设备上没有可以打开此文件的阅读器，请先安装 PDF/EPUB 阅读器", null)
            }
        }
    }
    private fun shareFile(args: Map<*, *>, result: MethodChannel.Result) {
        val uri = Uri.parse(args["uri"] as? String ?: "")
        startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = mime(args["fileName"] as? String ?: ""); putExtra(Intent.EXTRA_STREAM, uri); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }, "分享图书"))
        result.success(null)
    }

    // ── 本地书籍导入：选文件后复制到 cache，Dart 侧再流式上传到微信读书 ──
    private fun pickBookFile(result: MethodChannel.Result) {
        pendingBookFile = result
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }, PICK_BOOK_FILE)
    }
    private fun handleBookFile(resultCode: Int, data: Intent?) {
        val callback = pendingBookFile
        pendingBookFile = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { callback?.success(null); return }
        executor.execute {
            try {
                val name = queryOpenableName(uri) ?: "book.bin"
                val dir = File(cacheDir, "weread-import").apply { mkdirs() }
                val target = File(dir, name.replace(Regex("[/\\\\]"), "_"))
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(target).use { output -> input.copyTo(output, 256 * 1024) }
                } ?: throw IllegalStateException("无法读取所选文件")
                runOnUiThread { callback?.success(mapOf("path" to target.absolutePath, "name" to name, "size" to target.length())) }
            } catch (e: Exception) {
                runOnUiThread { callback?.error("PICK_FAILED", e.message ?: "读取文件失败", null) }
            }
        }
    }
    private fun pickFontFile(result: MethodChannel.Result) {
        pendingFontFile = result
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // 各家文件管理器对字体的 MIME 标注不统一（常见 application/octet-stream），
            // 这里放开为 */*，由 Dart 侧按扩展名与文件头校验。
            type = "*/*"
        }, PICK_FONT_FILE)
    }
    private fun handleFontFile(resultCode: Int, data: Intent?) {
        val callback = pendingFontFile
        pendingFontFile = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { callback?.success(null); return }
        executor.execute {
            try {
                val name = queryOpenableName(uri) ?: "font.ttf"
                val dir = File(cacheDir, "font-import").apply { mkdirs() }
                dir.listFiles()?.forEach { it.delete() }
                val target = File(dir, name.replace(Regex("[/\\\\]"), "_"))
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(target).use { output -> input.copyTo(output, 256 * 1024) }
                } ?: throw IllegalStateException("无法读取所选文件")
                runOnUiThread { callback?.success(mapOf("path" to target.absolutePath, "name" to name, "size" to target.length())) }
            } catch (e: Exception) {
                runOnUiThread { callback?.error("PICK_FAILED", e.message ?: "读取字体文件失败", null) }
            }
        }
    }
    private fun queryOpenableName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (_: Exception) { null }

    // ── 登录凭据：AES-GCM 加密后存进私有 prefs，密钥留在 AndroidKeyStore ──
    private fun aesKey(alias: String): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return generator.generateKey()
    }
    private fun encryptWithKeyStore(alias: String, value: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, aesKey(alias))
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(cipher.iv + encrypted, Base64.NO_WRAP)
    }
    private fun decryptWithKeyStore(alias: String, raw: String): String {
        val bytes = Base64.decode(raw, Base64.NO_WRAP)
        val iv = bytes.copyOfRange(0, 12)
        val payload = bytes.copyOfRange(12, bytes.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, aesKey(alias), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(payload), Charsets.UTF_8)
    }
    private fun readZlibSession(): String? {
        val encrypted = prefs.getString("sessionEncrypted", null)
        if (encrypted != null) {
            return try {
                decryptWithKeyStore(ZLIB_KEY_ALIAS, encrypted)
            } catch (_: Exception) {
                prefs.edit().remove("sessionEncrypted").apply()
                null
            }
        }
        // 兼容旧版明文 session：读到后自动迁移为加密存储并清除明文。
        val legacy = prefs.getString("session", null) ?: return null
        writeZlibSession(legacy)
        return legacy
    }
    private fun writeZlibSession(value: String?) {
        if (value == null) {
            prefs.edit().remove("session").remove("sessionEncrypted").apply()
            runCatching {
                val cm = android.webkit.CookieManager.getInstance()
                cm.removeAllCookies(null)
                cm.flush()
            }
            return
        }
        try {
            val encoded = encryptWithKeyStore(ZLIB_KEY_ALIAS, value)
            prefs.edit().putString("sessionEncrypted", encoded).remove("session").apply()
        } catch (_: Exception) {
            // 极少数异常 ROM KeyStore 不可用时回退保存，避免登录完全失效。
            prefs.edit().putString("session", value).remove("sessionEncrypted").apply()
        }
    }
    private fun readWereadSession(): String? {
        val raw = prefs.getString("wereadSession", null) ?: return null
        return try {
            decryptWithKeyStore(WEREAD_KEY_ALIAS, raw)
        } catch (_: Exception) {
            // 密钥被系统清除（换机、重置生物识别）后旧密文无法解开，按未连接处理。
            prefs.edit().remove("wereadSession").apply()
            null
        }
    }
    private fun writeWereadSession(value: String) {
        val encoded = encryptWithKeyStore(WEREAD_KEY_ALIAS, value)
        prefs.edit().putString("wereadSession", encoded).apply()
    }
}
