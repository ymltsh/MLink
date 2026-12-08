package com.example.code

import android.content.Context
import android.hardware.usb.*
import android.os.SystemClock
import java.io.*

/** USB Fastboot 协议。每次任务独占所选设备接口，不使用共享服务器。 */
object AndroidFastboot {
    private fun iface(device: UsbDevice) = (0 until device.interfaceCount).map { device.getInterface(it) }
        .firstOrNull { it.interfaceClass == 255 && it.interfaceSubclass == 66 && it.interfaceProtocol == 3 }

    fun execute(context: Context, task: AdbBridge.Task): Int {
        val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
        val devices = manager.deviceList.values.filter { iface(it) != null }
        var args = task.args
        var serial: String? = null
        if (args.firstOrNull() == "-s") { require(args.size >= 3); serial = args[1]; args = args.drop(2) }
        if (args.firstOrNull() == "devices") {
            devices.forEach { task.text("usb/${it.deviceId}\tfastboot\n") }; return 0
        }
        if (args.firstOrNull() in listOf("--version", "--help", "help")) {
            task.text("MLink Android USB Fastboot\n支持 devices、getvar、flash、boot、erase、reboot、continue、set_active、flashing 和 oem。\n大型镜像自动拆分、format、update/flashall 请使用 Windows 端官方 Fastboot。\n"); return 0
        }
        requireNotNull(serial) { "请先选择 Fastboot 设备" }
        val device = devices.firstOrNull { "usb/${it.deviceId}" == serial } ?: throw IOException("Fastboot 设备已离线，请刷新并重新选择")
        check(UsbAdbTransport.requestPermission(context, device)) { "未获得目标 USB 设备访问权限" }
        val slot = args.firstOrNull { it.startsWith("--slot=") }?.substringAfter('=')
        if (slot != null) require(slot in listOf("a", "b")) { "Android 端槽位仅支持 a / b" }
        args = args.filterNot { it.startsWith("--slot=") }
        require(args.isNotEmpty() && !args[0].startsWith('-')) { "Android 端不支持这些 Fastboot 选项，请查看帮助或使用 Windows 端" }
        val transport = Transport(manager, device, requireNotNull(iface(device)), task)
        task.resources.add(transport)
        try {
            task.check()
            fun partition(value: String): String {
                require(Regex("[A-Za-z0-9_.-]{1,64}").matches(value)) { "分区名称无效" }
                return if (slot == null || value.endsWith("_$slot")) value else "${value}_$slot"
            }
            when (args[0]) {
                "getvar" -> { require(args.size == 2); transport.command("getvar:${args[1]}") }
                "flash" -> {
                    require(args.size == 3)
                    val target = partition(args[1])
                    transport.download(File(args[2])); task.check(); transport.command("flash:$target")
                }
                "boot" -> { require(args.size == 2); transport.download(File(args[1])); task.check(); transport.command("boot") }
                "erase" -> { require(args.size == 2); transport.command("erase:${partition(args[1])}") }
                "reboot" -> {
                    require(args.size <= 2)
                    val target = args.getOrNull(1)
                    require(target == null || target in listOf("bootloader", "fastboot", "recovery"))
                    transport.command(if (target == null) "reboot" else "reboot-$target")
                }
                "continue" -> { require(args.size == 1); transport.command("continue") }
                "set_active" -> { require(args.size == 2 && args[1] in listOf("a", "b")); transport.command("set_active:${args[1]}") }
                "flashing" -> {
                    require(args.size == 2 && args[1] in listOf("unlock", "lock", "unlock_critical", "lock_critical", "get_unlock_ability"))
                    transport.command("flashing ${args[1]}")
                }
                "oem" -> { require(args.size >= 2); transport.command(args.joinToString(" ")) }
                else -> throw IOException("Android 端未实现此 Fastboot 操作，请查看帮助；update / format / flashall 可在 Windows 端执行")
            }
            return 0
        } finally { task.resources.remove(transport); transport.close() }
    }

    private class Transport(private val manager: UsbManager, private val device: UsbDevice,
                            private val iface: UsbInterface, private val task: AdbBridge.Task) : Closeable {
        private val input = (0 until iface.endpointCount).map { iface.getEndpoint(it) }.first { it.direction == UsbConstants.USB_DIR_IN && it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        private val output = (0 until iface.endpointCount).map { iface.getEndpoint(it) }.first { it.direction == UsbConstants.USB_DIR_OUT && it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        private val connection = manager.openDevice(device) ?: throw IOException("无法打开目标 Fastboot 设备")
        init { if (!connection.claimInterface(iface, true)) { connection.close(); throw IOException("Fastboot 接口正被其他应用占用") } }
        private fun write(bytes: ByteArray, length: Int = bytes.size) {
            var offset = 0
            while (offset < length) {
                task.check()
                val count = connection.bulkTransfer(output, bytes, offset, minOf(16384, length - offset), 15000)
                if (count <= 0) throw IOException("Fastboot USB 写入失败，请检查连接")
                offset += count
            }
        }
        private fun response(allowData: Boolean = false): String {
            val deadline = SystemClock.elapsedRealtime() + 30 * 60 * 1000
            val bytes = ByteArray(4096)
            while (SystemClock.elapsedRealtime() < deadline) {
                task.check()
                val count = connection.bulkTransfer(input, bytes, bytes.size, 1000)
                if (count < 0) {
                    if (!manager.deviceList.values.any { it.deviceId == device.deviceId }) throw IOException("Fastboot USB 设备已断开")
                    continue
                }
                if (count == 0) continue
                require(count >= 4) { "Fastboot 返回不完整状态" }
                val status = String(bytes, 0, 4, Charsets.US_ASCII)
                val message = String(bytes, 4, count - 4, Charsets.UTF_8).trimEnd('\u0000')
                when (status) {
                    "INFO" -> task.text("(bootloader) $message\n")
                    "TEXT" -> task.text(message)
                    "OKAY" -> { task.text("OKAY${if (message.isEmpty()) "" else " $message"}\n"); return message }
                    "FAIL" -> throw IOException("Fastboot FAIL: $message")
                    "DATA" -> { require(allowData && Regex("[0-9a-fA-F]{8}").matches(message)); return message }
                    else -> throw IOException("无法识别 Fastboot 状态：$status")
                }
            }
            throw IOException("Fastboot 等待设备响应超时；请查看设备屏幕确认当前状态")
        }
        fun command(command: String): String {
            require(command.toByteArray(Charsets.UTF_8).size <= 4096 && !command.contains('\u0000'))
            task.check(); write(command.toByteArray(Charsets.UTF_8)); return response()
        }
        fun download(file: File) {
            require(file.isFile && file.length() in 1..0xffffffffL) { "镜像不存在、为空或超过 Android 端单次传输上限" }
            val size = file.length()
            val maximum = runCatching { command("getvar:max-download-size").removePrefix("0x").toLong(16) }.getOrNull()
            if (maximum != null && maximum > 0 && size > maximum) throw IOException("镜像超出设备单次下载缓冲区；请使用 Windows 端 Fastboot 自动拆分镜像")
            write("download:${size.toString(16).padStart(8, '0')}".toByteArray(Charsets.US_ASCII))
            require(response(true).toLong(16) == size) { "设备确认的传输长度不匹配" }
            var sent = 0L; var last = -1
            file.inputStream().use { input ->
                val bytes = ByteArray(65536)
                while (sent < size) {
                    task.check(); val count = input.read(bytes, 0, minOf(bytes.size.toLong(), size - sent).toInt())
                    if (count <= 0) throw IOException("镜像读取中断")
                    write(bytes, count); sent += count
                    val percent = (sent * 100 / size).toInt()
                    if (percent / 5 != last / 5 || percent == 100) { task.text("发送镜像 $percent%\n"); last = percent }
                }
            }
            response()
        }
        override fun close() { runCatching { connection.releaseInterface(iface) }; connection.close() }
    }
}
