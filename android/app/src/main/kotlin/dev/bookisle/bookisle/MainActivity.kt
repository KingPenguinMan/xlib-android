package dev.bookisle.bookisle

import android.app.Activity
import android.content.*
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
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.security.KeyStore
import java.util.UUID
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private val records = java.util.concurrent.ConcurrentHashMap<String, JSONObject>()
        private var restored = false
        private const val CHANNEL = "dev.bookisle/native"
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
                "resumeDownload" -> { setDownloadState(call.arguments as? String ?: "", "running"); result.success(null) }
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

    private fun loadRecords() = synchronized(records) {
        if (restored) return
        val saved = runCatching { JSONArray(prefs.getString("downloads", "[]")) }.getOrElse { JSONArray() }
        for (i in 0 until saved.length()) {
            val record = saved.optJSONObject(i) ?: continue
            if (record.optString("status") in listOf("queued","running","paused")) {
                record.put("status","failed")
                record.put("error","上次下载被中断，点击重试可重新获取文件")
            }
            records[record.optString("id")] = record
        }
        // Previous versions appended a failed row on every retry. Keep only
        // the newest failure per book, and preserve all completed files.
        val failures = records.values.filter { it.optString("status") == "failed" }
            .groupBy { it.optJSONObject("book")?.optString("id").orEmpty() }
        for ((bookId, rows) in failures) {
            if (bookId.isBlank()) continue
            rows.sortedByDescending { it.optLong("created") }.drop(1)
                .forEach { records.remove(it.getString("id")) }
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
                val obj = JSONObject().apply {
                    put("id", nextId); put("title", title); put("status", "queued"); put("uri", "")
                    put("error", ""); put("fileName", fileName); put("received", 0); put("total", 0)
                    put("origin", args["origin"]); put("created", System.currentTimeMillis()); put("book", bookJson); put("path", "")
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
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            pendingStorageDownloads.add(pending)
            if (!storagePermissionRequestInFlight) {
                storagePermissionRequestInFlight = true
                requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_STORAGE_PERMISSION)
            }
        } else {
            executor.execute { performDownload(id, url, fileName, pending.headers) }
        }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_STORAGE_PERMISSION) return
        storagePermissionRequestInFlight = false
        val queued = pendingStorageDownloads.toList()
        pendingStorageDownloads.clear()
        if (grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            queued.forEach { task -> executor.execute { performDownload(task.id, task.url, task.fileName, task.headers) } }
        } else {
            synchronized(records) {
                queued.forEach { task ->
                    records[task.id]?.apply { put("status", "failed"); put("error", "需要允许存储权限才能保存到 Download/Books") }
                }
                saveRecordsLocked()
            }
        }
    }
    private fun cancelDownload(id: String) = synchronized(records) { records.remove(id); saveRecordsLocked() }
    private fun setDownloadState(id: String, state: String) {
        updateRecord(id) { put("status", state) }
    }
    private fun performDownload(id: String, urlString: String, fileName: String, rawHeaders: Map<*, *>?, attempt: Int = 0) {
        if (recordStatus(id) == null) return
        var createdUri: Uri? = null
        var connection: HttpURLConnection? = null
        try {
            while (recordStatus(id) == "paused") Thread.sleep(250)
            if (!updateRecord(id) { put("status", "running"); put("error", ""); put("received", 0) }) return
            val origin = Uri.parse(recordString(id, "origin"))
            var targetUrl = Uri.parse(urlString)
            var redirectCount = 0
            while (true) {
                require(targetUrl.scheme == "https" && !targetUrl.host.isNullOrBlank() && targetUrl.userInfo == null) { "下载地址无效" }
                val next = openHttpConnection(URL(targetUrl.toString()))
                connection = next
                next.connectTimeout = 15000; next.readTimeout = 120000; next.instanceFollowRedirects = false
                next.useCaches = false
                next.setRequestProperty("Accept-Encoding","identity")
                rawHeaders?.forEach { (k,v) ->
                    if (v != null && k != null && (targetUrl.authority == origin.authority || k.toString().equals("User-Agent", true)))
                        next.setRequestProperty(k.toString(),v.toString())
                }
                if (next.responseCode !in listOf(301,302,303,307,308)) break
                require(++redirectCount <= 5) { "下载地址跳转过多" }
                targetUrl = Uri.parse(URL(next.url, requireNotNull(next.getHeaderField("Location"))).toString())
                next.disconnect()
            }
            val conn = requireNotNull(connection)
            if (conn.responseCode !in 200..299) throw IllegalStateException("HTTP ${conn.responseCode}：下载链接不可用，请重新获取链接或切换线路")
            val total = conn.contentLengthLong
            updateRecord(id) { put("total", if (total > 0) total else 0) }
            val tree = directoryUri(); var outputUri: Uri? = null; var local: File? = null
            if (tree != null) {
                // 建文件前先删同名（含上次失败留下的 0 字节 / 半截文件），
                // 否则 SAF 会自动改名成「xxx (1).epub」「xxx (2).epub」越堆越多。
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
            if (tree != null && outputUri == null) throw IllegalStateException("无法写入已选目录，请在侧边栏重新选择下载目录")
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
            val out = if (local != null) FileOutputStream(local) else contentResolver.openOutputStream(outputUri!!) ?: throw IllegalStateException("无法打开下载目录")
            conn.inputStream.use { input -> out.use { output ->
                val buffer = ByteArray(256 * 1024); var received = 0L
                var lastSaved = System.currentTimeMillis()
                while (true) {
                    val status = recordStatus(id)
                    if (status == null || status == "cancelled") throw InterruptedException("cancelled")
                    while (recordStatus(id) == "paused") {
                        Thread.sleep(250)
                    }
                    if (recordStatus(id) == null) throw InterruptedException("cancelled")
                    val count = input.read(buffer); if (count < 0) break
                    output.write(buffer, 0, count); received += count
                    val now = System.currentTimeMillis()
                    if (received - recordLong(id, "received") >= 1024 * 1024 || now - lastSaved >= 1000) {
                        updateRecord(id) { put("received", received) }; lastSaved = now
                    }
                }
                if (received == 0L) throw java.io.EOFException("下载文件为空")
                if (total > 0 && received != total) throw java.io.EOFException("下载中断，文件不完整")
                updateRecord(id, save = false) { put("received", received) }
            } }
            val finalUri = outputUri ?: throw IllegalStateException("下载文件位置不可用")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && finalUri.authority == MediaStore.AUTHORITY) {
                contentResolver.update(finalUri, ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }, null, null)
            }
            updateRecord(id) {
                put("received", if (total > 0) total else optLong("received"))
                put("status", "complete")
                put("uri", finalUri.toString())
            }
        } catch (e: InterruptedException) {
            deleteCreatedUri(createdUri)
            recordString(id, "path").takeIf { it.isNotEmpty() }?.let { runCatching { File(it).delete() } }
            updateRecord(id) { put("status", "cancelled"); put("error", "已取消") }
        }
        catch (e: Exception) {
            deleteCreatedUri(createdUri)
            recordString(id, "path").takeIf { it.isNotEmpty() }?.let { runCatching { File(it).delete() } }
            connection?.disconnect()
            if (recordStatus(id) == null) return
            if ((e is java.net.SocketException || e is java.net.SocketTimeoutException ||
                    e is java.net.UnknownHostException || e is java.io.EOFException) && attempt < 3) {
                updateRecord(id) {
                    put("error", "网络中断，${5 * (attempt + 1)} 秒后自动重新下载（${attempt + 1}/3）")
                    put("received", 0)
                }
                var remaining = 5 * (attempt + 1) * 4
                while (remaining > 0) {
                    val status = recordStatus(id) ?: return
                    Thread.sleep(250)
                    if (status != "paused") remaining--
                }
                performDownload(id, urlString, fileName, rawHeaders, attempt + 1)
            } else {
                updateRecord(id) {
                    put("status", "failed")
                    put("error", "${e.message ?: "下载失败"}；可点重试重新获取链接，或在侧边栏检测线路")
                }
            }
        } finally {
            connection?.disconnect()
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
