package com.example.code

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.muntashirakon.adb.AbsAdbConnectionManager
import io.github.muntashirakon.adb.AdbStream
import java.io.*
import java.math.BigInteger
import java.net.URI
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.cert.Certificate
import java.util.Date
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import javax.security.auth.x500.X500Principal

/** 所有任务均绑定明确设备，关闭任务只关闭其拥有的流，不停止其他 ADB 客户端。 */
class AdbBridge(private val activity: Activity) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object { @Volatile var instance: AdbBridge? = null }
    private val main = Handler(Looper.getMainLooper())
    val workers = Executors.newCachedThreadPool()
    private val counter = AtomicInteger(1)
    private val tasks = ConcurrentHashMap<Int, Task>()
    private val connections = ConcurrentHashMap<String, Manager>()
    private val connecting = ConcurrentHashMap.newKeySet<String>()
    private val usbTransports = ConcurrentHashMap<String, UsbAdbTransport>()
    private var sink: EventChannel.EventSink? = null
    private val keys by lazy { AdbIdentity.load(activity) }
    inner class Manager : AbsAdbConnectionManager() {
        init { setApi(35); setTimeout(25, TimeUnit.SECONDS) }
        override fun getPrivateKey(): PrivateKey = keys.first
        override fun getCertificate(): Certificate = keys.second
        override fun getDeviceName(): String = "MLink"
    }
    inner class Task(val id: Int, val executable: String, val args: List<String>) {
        val cancelled = AtomicBoolean(false)
        val resources = CopyOnWriteArrayList<Closeable>()
        var future: Future<*>? = null
        @Volatile var input: OutputStream? = null
        val inputWorker = Executors.newSingleThreadExecutor()
        private val finished = AtomicBoolean(false)
        fun check() { if (cancelled.get() || Thread.currentThread().isInterrupted) throw InterruptedIOException("已取消") }
        fun own(stream: AdbStream): AdbStream {
            resources.add(stream)
            if (cancelled.get()) { resources.remove(stream); runCatching { stream.close() }; check() }
            return stream
        }
        fun out(data: ByteArray) = emit(id, "stdout", data)
        fun text(text: String) = out(text.toByteArray(Charsets.UTF_8))
        fun finish(code: Int) {
            if (!finished.compareAndSet(false, true)) return
            inputWorker.shutdown()
            for (resource in resources) runCatching { resource.close() }
            tasks.remove(id)
            main.post { sink?.success(mapOf("id" to id, "kind" to "exit", "code" to code)) }
        }
        fun cancel() {
            cancelled.set(true)
            future?.cancel(true)
            workers.execute { finish(130) }
        }
    }
    init { instance = this }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null; tasks.values.toList().forEach { it.cancel() } }
    private fun emit(id: Int, kind: String, data: ByteArray) {
        main.post { sink?.success(mapOf("id" to id, "kind" to kind, "data" to data)) }
    }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> workers.execute {
                try { keys; activity.assets.open("scrcpy-server").use { }; main.post { result.success(null) } }
                catch (e: Exception) { main.post { result.error("ADB_INIT", e.message, null) } }
            }
            "start" -> {
                val executable = call.argument<String>("executable") ?: ""
                val args = call.argument<List<String>>("arguments") ?: emptyList()
                if (executable !in listOf("adb", "scrcpy", "fastboot") || args.any { it.contains('\u0000') }) {
                    result.error("ARGUMENT", "无效的工具参数", null); return
                }
                val task = Task(counter.getAndIncrement(), executable, args)
                tasks[task.id] = task
                result.success(task.id)
            }
            "resume" -> {
                val task = tasks[call.argument<Int>("id")]
                if (task == null) { result.error("TASK", "任务已关闭", null); return }
                if (task.future == null) task.future = workers.submit {
                    try { task.check(); task.finish(execute(task)) }
                    catch (e: Exception) {
                        if (!task.cancelled.get()) {
                            var message = e.message ?: e.javaClass.simpleName
                            if (task.args.firstOrNull() == "pair") task.args.lastOrNull()?.let { message = message.replace(it, "******") }
                            emit(task.id, "stderr", "${if (task.executable == "fastboot") "Fastboot" else "ADB"} 操作失败：$message\n".toByteArray())
                        }
                        task.finish(if (task.cancelled.get()) 130 else 1)
                    }
                }
                result.success(null)
            }
            "cancel" -> { tasks[call.argument<Int>("id")]?.cancel(); result.success(null) }
            "stdin" -> {
                val task = tasks[call.argument<Int>("id")]
                val bytes = call.argument<ByteArray>("bytes")
                val arguments = task?.args?.let { if (it.firstOrNull() == "-s") it.drop(2) else it }
                if (task == null || task.executable != "adb" || arguments != listOf("shell") || bytes == null || bytes.size > 65536) { result.error("STDIN", "当前任务不接受输入", null); return }
                try { task.inputWorker.execute {
                    try {
                        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
                        while (task.input == null && tasks[task.id] === task && System.nanoTime() < deadline) { task.check(); Thread.sleep(25) }
                        task.check()
                        check(tasks[task.id] === task) { "任务已结束" }
                        val input = task.input ?: throw IOException("Shell 尚未就绪，请重试")
                        input.write(bytes); input.flush(); main.post { result.success(null) }
                    }
                    catch (e: Exception) { main.post { result.error("STDIN", "发送输入失败", null) } }
                } } catch (e: RejectedExecutionException) { result.error("STDIN", "任务已结束", null) }
            }
            "closeStdin" -> { tasks[call.argument<Int>("id")]?.let { task -> workers.execute { runCatching { task.input?.close() } } }; result.success(null) }
            else -> result.notImplemented()
        }
    }
    private fun endpoint(value: String): Pair<String, Int> {
        val uri = URI("tcp://$value")
        require(uri.host != null && uri.port in 1..65535 && uri.rawUserInfo == null && uri.path.isNullOrEmpty()) { "请提供有效的设备地址和连接端口" }
        return Pair(uri.host, uri.port)
    }
    fun manager(serial: String): Manager = connections[serial]?.takeIf { it.isConnected }
        ?: throw IOException("设备未连接，请先连接目标设备的无线调试端口")
    fun quote(value: String) = "'" + value.replace("'", "'\"'\"'") + "'"
    private fun command(args: List<String>) = if (args.size == 1) args[0] else args.joinToString(" ") { quote(it) }
    private fun execute(task: Task): Int {
        if (task.executable == "fastboot") return AndroidFastboot.execute(activity, task)
        var args = task.args
        var serial: String? = null
        if (args.firstOrNull() == "-s") { require(args.size >= 3); serial = args[1]; args = args.drop(2) }
        if (task.executable == "scrcpy") {
            val session = AndroidMirror(this, task, manager(requireNotNull(serial)), args)
            task.resources.add(session)
            AndroidMirror.sessions[task.id] = session
            main.post { activity.startActivity(Intent(activity, MirrorActivity::class.java).putExtra("session", task.id)) }
            return session.await()
        }
        when (args.firstOrNull()) {
            "devices" -> {
                refreshUsb(task)
                task.text("List of devices attached\n")
                for ((name, manager) in connections.toSortedMap()) {
                    task.text("$name\t${if (manager.isConnected) "device" else "offline"} product:android model:Android device:wireless\n")
                }
            }
            "connect" -> {
                val target = args.getOrNull(1) ?: throw IOException("请填写设备地址")
                val (host, port) = endpoint(target)
                check(connecting.add(target)) { "该设备正在连接，请稍候" }
                try {
                    val existing = connections[target]
                    if (existing?.isConnected == true) { task.text("already connected to $target\n"); return 0 }
                    existing?.disconnect()
                    val manager = Manager()
                    val cancelConnection = Closeable { manager.adbConnection?.close() }
                    task.resources.add(cancelConnection)
                    try {
                        check(manager.connect(host, port)) { "连接超时，请检查目标设备的授权与无线调试端口" }
                        task.check()
                        connections[target] = manager
                        task.resources.remove(cancelConnection)
                        task.text("connected to $target\n")
                    } catch (e: Exception) { runCatching { manager.disconnect() }; throw e }
                } finally { connecting.remove(target) }
            }
            "pair" -> {
                require(args.size == 3 && Regex("[0-9]{6}").matches(args[2])) { "请输入六位配对码" }
                val (host, port) = endpoint(args[1])
                check(Manager().pair(host, port, args[2])) { "配对失败，请重新获取配对码" }
                task.text("配对成功，请使用设备的连接端口连接（不是配对端口）\n")
            }
            "disconnect" -> {
                val target = args.getOrNull(1) ?: throw IOException("请明确指定设备")
                connections.remove(target)?.disconnect()
                usbTransports.remove(target)?.close()
                task.text("disconnected $target\n")
            }
            "version", "--version", "help", "--help", "start-server", "server-status" -> task.text("MLink Android ADB protocol client\n")
            else -> {
                val manager = manager(requireNotNull(serial) { "请先选择设备" })
                when (args.firstOrNull()) {
                    "shell" -> {
                        if (args.size == 1) {
                            val stream = task.own(manager.openStream("shell:"))
                            task.input = stream.openOutputStream()
                            copyOutput(task, stream.openInputStream())
                        } else return shell(task, manager, command(args.drop(1)))
                    }
                    "get-state" -> task.text("device\n")
                    "logcat" -> return shell(task, manager, command(listOf("logcat") + args.drop(1)))
                    "sideload" -> {
                        require(args.size == 2)
                        val file = File(args[1]); require(file.isFile && file.length() > 0) { "请选择有效 ZIP 文件" }
                        val size = file.length(); val blockSize = 65536
                        val stream = task.own(manager.openStream("sideload-host:$size:$blockSize"))
                        val input = DataInputStream(stream.openInputStream()); val output = stream.openOutputStream()
                        RandomAccessFile(file, "r").use { source ->
                            val request = ByteArray(8)
                            var sent = 0L; var last = -1
                            while (true) {
                                task.check(); input.readFully(request)
                                val text = String(request, Charsets.US_ASCII)
                                if (text == "DONEDONE") { task.text("包传输结束，请在 Recovery 屏幕确认安装结果。\n"); break }
                                if (text == "FAILFAIL") throw IOException("Recovery 返回安装失败，请查看设备屏幕")
                                require(Regex("[0-9]{8}").matches(text)) { "Sideload 返回无效块号" }
                                val offset = text.toLong() * blockSize
                                require(offset < size) { "Recovery 请求超出文件范围" }
                                val bytes = ByteArray(minOf(blockSize.toLong(), size - offset).toInt())
                                source.seek(offset); source.readFully(bytes); output.write(bytes); output.flush(); sent += bytes.size
                                val percent = (sent * 47 / size).coerceAtMost(100).toInt()
                                if (percent != last) { task.text("Sideload 传输 $percent%\n"); last = percent }
                            }
                        }
                    }
                    "exec-out" -> {
                        val stream = task.own(manager.openStream("exec:" + command(args.drop(1))))
                        copyOutput(task, stream.openInputStream())
                    }
                    "push", "pull" -> {
                        val paths = args.drop(1).filter { it != "-a" && it != "-p" }
                        require(paths.size == 2) { "文件传输需明确指定源和目标" }
                        Sync(manager, task).use {
                            if (args[0] == "push") it.push(File(paths[0]), paths[1]) else it.pull(paths[0], File(paths[1]))
                        }
                        task.text("100%\n")
                    }
                    "install" -> {
                        val apk = File(args.last())
                        require(apk.isFile) { "安装包不存在" }
                        val remote = "/data/local/tmp/mlink-install-${task.id}.apk"
                        try {
                            Sync(manager, task).use { it.push(apk, remote) }
                            return shell(task, manager, "pm install ${args.drop(1).dropLast(1).joinToString(" ") { quote(it) }} ${quote(remote)}; result=\$?; rm -f -- ${quote(remote)}; exit \$result")
                        } finally { cleanup(manager, remote) }
                    }
                    "reboot", "tcpip", "usb", "root", "unroot" -> {
                        val service = args[0] + ":" + args.drop(1).joinToString(" ")
                        copyOutput(task, task.own(manager.openStream(service)).openInputStream())
                    }
                    "reconnect" -> {
                        connections.remove(serial)?.disconnect()
                        usbTransports.remove(serial)?.close()
                        refreshUsb(task)
                        task.text("重新枚举 USB 设备\n")
                    }
                    else -> throw IOException("Android ADB 暂不识别此操作：${args.firstOrNull()}")
                }
            }
        }
        return 0
    }
    private fun refreshUsb(task: Task) {
        val usb = activity.getSystemService(android.content.Context.USB_SERVICE) as android.hardware.usb.UsbManager
        val devices = usb.deviceList.values.filter { UsbAdbTransport.adbInterface(it) != null }
        val ids = devices.map { "usb/${it.deviceId}" }.toSet()
        for ((serial, transport) in usbTransports.entries.toList()) if (serial !in ids) {
            usbTransports.remove(serial); transport.close(); connections.remove(serial)?.disconnect()
        }
        for (device in devices) {
            task.check()
            val serial = "usb/${device.deviceId}"
            if (connections[serial]?.isConnected == true || !connecting.add(serial)) continue
            try {
                if (!UsbAdbTransport.requestPermission(activity, device)) {
                    task.text("$serial\tunauthorized\n"); continue
                }
                connections.remove(serial)?.disconnect(); usbTransports.remove(serial)?.close()
                val transport = UsbAdbTransport(activity, device)
                val manager = Manager()
                val abort = Closeable { transport.close(); manager.adbConnection?.close() }
                task.resources.add(abort)
                try {
                    check(manager.connect("127.0.0.1", transport.port)) { "请在目标设备上允许 USB 调试" }
                    task.check()
                    connections[serial] = manager; usbTransports[serial] = transport
                    task.resources.remove(abort)
                } catch (e: Exception) { transport.close(); runCatching { manager.disconnect() }; throw e }
            } finally { connecting.remove(serial) }
        }
    }
    fun cleanup(manager: Manager, path: String) {
        runCatching { manager.openStream("shell:rm -f -- ${quote(path)}").use { stream ->
            val buffer = ByteArray(4096); while (stream.openInputStream().read(buffer) > 0) { }
        } }
    }
    private fun copyOutput(task: Task, input: InputStream) {
        val buffer = ByteArray(32768)
        while (true) {
            task.check()
            val count = try { input.read(buffer) } catch (e: IOException) { if (e.message == "Stream closed.") -1 else throw e }
            if (count < 0) return
            if (count > 0) task.out(buffer.copyOf(count))
        }
    }
    fun shell(task: Task, manager: Manager, command: String): Int {
        val stream = task.own(manager.openStream("shell,v2,raw:$command"))
        val input = DataInputStream(stream.openInputStream())
        while (true) {
            task.check()
            val kind = input.readUnsignedByte()
            val size = Integer.reverseBytes(input.readInt())
            require(size in 0..(16 * 1024 * 1024)) { "ADB shell 数据长度无效" }
            val bytes = ByteArray(size); input.readFully(bytes)
            when (kind) {
                1 -> task.out(bytes)
                2 -> emit(task.id, "stderr", bytes)
                3 -> return bytes.firstOrNull()?.toInt()?.and(255) ?: 1
            }
        }
    }
    inner class Sync(manager: Manager, private val task: Task) : Closeable {
        private val stream = task.own(manager.openStream("sync:"))
        private val input = DataInputStream(stream.openInputStream())
        private val output = DataOutputStream(stream.openOutputStream())
        private fun packet(id: String, bytes: ByteArray) {
            task.check(); output.writeBytes(id); output.writeInt(Integer.reverseBytes(bytes.size)); output.write(bytes); output.flush()
        }
        private fun number() = Integer.reverseBytes(input.readInt())
        private fun id(): String { val bytes = ByteArray(4); input.readFully(bytes); return String(bytes, Charsets.US_ASCII) }
        private fun fail(): Nothing {
            val size = number(); require(size in 0..65536); val message = ByteArray(size); input.readFully(message)
            throw IOException(String(message, Charsets.UTF_8))
        }
        private fun stat(path: String): Pair<Int, Long> {
            packet("STAT", path.toByteArray())
            val id = id(); if (id == "FAIL") fail(); require(id == "STAT")
            val mode = number(); val size = number().toLong() and 0xffffffffL; number()
            require(mode != 0) { "目标文件不存在或不可读取" }
            return Pair(mode, size)
        }
        fun push(file: File, path: String) {
            task.check()
            if (file.isDirectory) {
                // 创建目录通过独立 shell 流，文件正文仍使用二进制 sync 协议。
                check(shell(task, managerFor(), "mkdir -p -- ${quote(path)}") == 0)
                val canonical = file.canonicalFile.toPath()
                for (child in file.listFiles() ?: throw IOException("无法读取目录")) {
                    require(child.canonicalFile.toPath().startsWith(canonical)) { "不跟随目录外的符号链接" }
                    push(child, "$path/${child.name}")
                }
                return
            }
            require(file.isFile) { "源文件不存在" }
            packet("SEND", "$path,33188".toByteArray())
            var sent = 0L; var last = -1
            file.inputStream().use { source ->
                val buffer = ByteArray(65536)
                while (true) {
                    task.check(); val count = source.read(buffer); if (count < 0) break
                    packet("DATA", buffer.copyOf(count)); sent += count
                    val percent = (sent * 100 / file.length().coerceAtLeast(1)).toInt()
                    if (percent != last) { task.text("$percent%\n"); last = percent }
                }
            }
            output.writeBytes("DONE"); output.writeInt(Integer.reverseBytes((file.lastModified() / 1000).toInt())); output.flush()
            val response = id(); if (response == "FAIL") fail(); require(response == "OKAY"); number()
        }
        private val connectionManager = manager
        private fun managerFor() = connectionManager
        fun pull(path: String, target: File) {
            task.check()
            val (mode, size) = stat(path)
            if (mode and 0xf000 == 0x4000) {
                packet("LIST", path.toByteArray())
                val names = mutableListOf<String>()
                while (true) {
                    val response = id()
                    if (response == "FAIL") fail()
                    if (response == "DONE") { repeat(4) { number() }; break }
                    require(response == "DENT")
                    number(); number(); number(); val count = number(); require(count in 1..4096)
                    val bytes = ByteArray(count); input.readFully(bytes); val name = String(bytes, Charsets.UTF_8)
                    if (name == "." || name == "..") continue
                    require(!name.contains('/') && !name.contains('\\') && !name.contains('\u0000')) { "目标目录包含不安全路径" }
                    names.add(name)
                }
                target.mkdirs()
                for (name in names) pull("$path/$name", File(target, name))
                return
            }
            require(mode and 0xf000 != 0xa000) { "下载符号链接前请先选择实际文件" }
            val destination = if (target.isDirectory) File(target, File(path).name) else target
            destination.parentFile?.mkdirs()
            val partial = File.createTempFile(".mlink-", ".partial", destination.parentFile)
            try {
                packet("RECV", path.toByteArray())
                var received = 0L; var last = -1
                partial.outputStream().use { file ->
                    while (true) {
                        task.check(); val response = id()
                        if (response == "FAIL") fail()
                        val count = number()
                        if (response == "DONE") break
                        require(response == "DATA" && count in 0..65536)
                        val bytes = ByteArray(count); input.readFully(bytes); file.write(bytes); received += count
                        val percent = (received * 100 / size.coerceAtLeast(1)).coerceAtMost(100).toInt()
                        if (percent != last) { task.text("$percent%\n"); last = percent }
                    }
                }
                require(received == size) { "文件传输不完整" }
                task.check()
                if (!partial.renameTo(destination)) throw IOException("无法保存下载文件")
            } finally { partial.delete() }
        }
        override fun close() { stream.close(); task.resources.remove(stream) }
    }
    fun dispose() {
        instance = null
        tasks.values.toList().forEach { it.cancel() }
        connections.values.forEach { runCatching { it.adbConnection?.close() } }
        connections.clear()
        usbTransports.values.forEach { it.close() }; usbTransports.clear()
        workers.shutdown()
    }
}
