package com.example.code

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.util.Base64
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var bridge: AdbBridge? = null
    private val filesWorker = Executors.newSingleThreadExecutor()
    private var directoryResult: MethodChannel.Result? = null
    private val exports = mutableMapOf<String, Uri>()
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        bridge = AdbBridge(this)
        MethodChannel(engine.dartExecutor.binaryMessenger, "mlink/adb").setMethodCallHandler(bridge)
        EventChannel(engine.dartExecutor.binaryMessenger, "mlink/adb_events").setStreamHandler(bridge)
        MethodChannel(engine.dartExecutor.binaryMessenger, "mlink/network_interfaces").setMethodCallHandler { call, result ->
            if (call.method != "list") result.notImplemented()
            else try { result.success(networks()) } catch (e: Exception) { result.error("NETWORK", e.message, null) }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "mlink/android").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickDirectory" -> {
                    if (directoryResult != null) { result.error("BUSY", "请先关闭目录选择窗口", null) }
                    else {
                        directoryResult = result
                        try { startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), 701) }
                        catch (e: Exception) { directoryResult = null; result.error("PICKER", e.message, null) }
                    }
                }
                "exportDirectory" -> filesWorker.execute {
                    try {
                        val path = requireNotNull(call.argument<String>("path"))
                        val uri = synchronized(exports) { exports.remove(path) }
                        if (uri != null) {
                            val target = requireNotNull(DocumentFile.fromTreeUri(this, uri))
                            require(target.canWrite()) { "保存目录不可写，请重新选择目录" }
                            for (file in File(path).listFiles() ?: emptyArray()) copyToDocuments(file, target)
                        }
                        runOnUiThread { result.success(null) }
                    } catch (e: Exception) { runOnUiThread { result.error("SAVE", "保存到所选目录失败，本机副本已保留：${e.message}", null) } }
                }
                "readApk" -> filesWorker.execute {
                    try {
                        val path = requireNotNull(call.argument<String>("path"))
                        @Suppress("DEPRECATION") val info = packageManager.getPackageArchiveInfo(path, 0)
                            ?: throw IllegalArgumentException("APK 元数据无效")
                        val app = requireNotNull(info.applicationInfo)
                        app.sourceDir = path; app.publicSourceDir = path
                        val icon = runCatching {
                            val drawable = app.loadIcon(packageManager)
                            val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
                            drawable.setBounds(0, 0, 96, 96); drawable.draw(Canvas(bitmap))
                            val output = ByteArrayOutputStream(); bitmap.compress(Bitmap.CompressFormat.PNG, 100, output); bitmap.recycle()
                            Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
                        }.getOrNull()
                        @Suppress("DEPRECATION") val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                        val data = mapOf("package" to info.packageName, "label" to app.loadLabel(packageManager).toString(),
                            "version" to info.versionName, "code" to code, "icon" to icon)
                        runOnUiThread { result.success(data) }
                    } catch (e: Exception) { runOnUiThread { result.error("APK", e.message, null) } }
                }
                "listLocalFiles" -> filesWorker.execute {
                    val roots = listOf(File(filesDir, "exports"), File(applicationInfo.dataDir, "app_flutter/MagicLink_Screenshots"),
                        File(getExternalFilesDir(android.os.Environment.DIRECTORY_MOVIES), "MLink"))
                    val files = roots.filter { it.isDirectory }.flatMap { root -> root.walkTopDown().filter { it.isFile && !it.name.endsWith(".partial") }.toList() }
                        .sortedByDescending { it.lastModified() }.take(500)
                        .map { mapOf("path" to it.path, "name" to it.name, "size" to it.length()) }
                    runOnUiThread { result.success(files) }
                }
                "licenses" -> filesWorker.execute {
                    val entries = (assets.list("licenses") ?: emptyArray()).map { name ->
                        mapOf("name" to name, "text" to assets.open("licenses/$name").bufferedReader().use { it.readText() })
                    }
                    runOnUiThread { result.success(entries) }
                }
                "openFile" -> try {
                    val file = File(requireNotNull(call.argument<String>("path")))
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val mime = when (file.extension.lowercase()) { "png" -> "image/png"; "jpg", "jpeg" -> "image/jpeg"; "mp4" -> "video/mp4"; "apk" -> "application/vnd.android.package-archive"; else -> "application/octet-stream" }
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType(mime)
                        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "打开或保存文件"))
                    result.success(null)
                } catch (e: Exception) { result.error("OPEN", e.message, null) }
                else -> result.notImplemented()
            }
        }
    }
    private fun copyToDocuments(file: File, target: DocumentFile) {
        if (file.isDirectory) {
            val child = requireNotNull(target.createDirectory(file.name)) { "无法创建保存目录" }
            for (entry in file.listFiles() ?: emptyArray()) copyToDocuments(entry, child)
        } else {
            val document = requireNotNull(target.createFile("application/octet-stream", file.name)) { "无法创建保存文件" }
            try { contentResolver.openOutputStream(document.uri, "w").use { output ->
                requireNotNull(output); file.inputStream().use { it.copyTo(output) }
            } } catch (e: Exception) { document.delete(); throw e }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 701) {
            val result = directoryResult; directoryResult = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) result?.success(null)
            else {
                runCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
                val path = File(filesDir, "exports").apply { mkdirs() }.let { File.createTempFile("save-", "", it).apply { delete(); mkdir() } }.path
                synchronized(exports) { exports[path] = uri }
                result?.success(path)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
    private fun networks(): List<Map<String, Any>> {
        val connectivity = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        return connectivity.allNetworks.flatMap { network ->
            val capabilities = connectivity.getNetworkCapabilities(network)
            val wifi = capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
            val ethernet = capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true
            if ((!wifi && !ethernet) || capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) return@flatMap emptyList()
            val link = connectivity.getLinkProperties(network) ?: return@flatMap emptyList()
            link.linkAddresses.filter { it.address is Inet4Address }.map { address ->
                val iface = NetworkInterface.getByInetAddress(address.address)
                mapOf("index" to (iface?.index ?: network.hashCode()), "name" to (link.interfaceName ?: "网络"),
                    "description" to if (wifi) "Wi-Fi" else "以太网", "address" to address.address.hostAddress.orEmpty(),
                    "prefixLength" to address.prefixLength, "type" to if (wifi) 71 else 6,
                    "up" to (iface?.isUp ?: true), "hardware" to true,
                    "hasGateway" to link.routes.any { it.isDefaultRoute }, "metric" to 0)
            }
        }
    }
    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        directoryResult?.success(null); directoryResult = null
        bridge?.dispose(); bridge = null
        filesWorker.shutdown()
        super.cleanUpFlutterEngine(engine)
    }
}
