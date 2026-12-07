package com.example.code

import android.app.PendingIntent
import android.content.*
import android.hardware.usb.*
import android.os.Build
import java.io.*
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** 将本应用获准的 USB ADB 接口接入同一协议实现；不访问其他 USB 接口。 */
class UsbAdbTransport(private val context: Context, val device: UsbDevice) : Closeable {
    companion object {
        fun adbInterface(device: UsbDevice): UsbInterface? = (0 until device.interfaceCount)
            .map { device.getInterface(it) }.firstOrNull {
                it.interfaceClass == 255 && it.interfaceSubclass == 66 && it.interfaceProtocol == 1
            }
        fun requestPermission(context: Context, device: UsbDevice): Boolean {
            val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
            if (manager.hasPermission(device)) return true
            val latch = CountDownLatch(1)
            val action = context.packageName + ".USB_ADB_PERMISSION." + device.deviceId
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) { if (intent?.action == action) latch.countDown() }
            }
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
            else { @Suppress("DEPRECATION") context.registerReceiver(receiver, IntentFilter(action)) }
            try {
                val pending = PendingIntent.getBroadcast(context, device.deviceId,
                    Intent(action).setPackage(context.packageName), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                manager.requestPermission(device, pending)
                latch.await(25, TimeUnit.SECONDS)
                return manager.hasPermission(device)
            } finally { context.unregisterReceiver(receiver) }
        }
    }
    private val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val iface = requireNotNull(adbInterface(device))
    private val input = (0 until iface.endpointCount).map { iface.getEndpoint(it) }.first { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_IN }
    private val output = (0 until iface.endpointCount).map { iface.getEndpoint(it) }.first { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT }
    private val connection = requireNotNull(manager.openDevice(device)) { "无法打开 USB 设备，请重新插拔并授权" }
    private val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
    private val closed = AtomicBoolean(false)
    private var socket: Socket? = null
    val port get() = server.localPort
    init {
        check(connection.claimInterface(iface, true)) { "USB ADB 接口正被其他应用占用" }
        Thread({
            try {
                server.soTimeout = 10000
                val client = server.accept(); socket = client; server.close()
                client.tcpNoDelay = true
                val toDevice = Thread({
                    try {
                        val source = DataInputStream(client.getInputStream())
                        while (!closed.get()) {
                            val header = ByteArray(24); source.readFully(header)
                            val length = (header[12].toInt() and 255) or ((header[13].toInt() and 255) shl 8) or
                                ((header[14].toInt() and 255) shl 16) or ((header[15].toInt() and 255) shl 24)
                            require(length in 0..(1024 * 1024))
                            writeUsb(header)
                            val payload = ByteArray(length); source.readFully(payload)
                            if (length > 0) writeUsb(payload)
                        }
                    } catch (_: Exception) { } finally { close() }
                }, "mlink-usb-out").apply { isDaemon = true; start() }
                val buffer = ByteArray(16384)
                val destination = client.getOutputStream()
                while (!closed.get()) {
                    val count = connection.bulkTransfer(input, buffer, buffer.size, 1000)
                    if (count > 0) { destination.write(buffer, 0, count); destination.flush() }
                    else if (!manager.deviceList.values.any { it.deviceId == device.deviceId }) break
                }
                toDevice.interrupt()
            } catch (_: Exception) { } finally { close() }
        }, "mlink-usb-in").apply { isDaemon = true; start() }
    }
    private fun writeUsb(bytes: ByteArray) {
        var offset = 0
        while (offset < bytes.size && !closed.get()) {
            val count = connection.bulkTransfer(output, bytes, offset, minOf(16384, bytes.size - offset), 5000)
            if (count <= 0) throw IOException("USB 连接已中断")
            offset += count
        }
        if (closed.get()) throw IOException("USB 会话已关闭")
    }
    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        runCatching { socket?.close() }; runCatching { server.close() }
        runCatching { connection.releaseInterface(iface) }; connection.close()
    }
}
