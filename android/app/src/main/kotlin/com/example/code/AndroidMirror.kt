package com.example.code

import android.media.*
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.github.muntashirakon.adb.AdbStream
import java.io.*
import java.nio.ByteBuffer
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicBoolean

/** 固定使用 scrcpy 3.3.4 的协议，和打包时校验的服务端一一对应。 */
class AndroidMirror(val bridge: AdbBridge, val task: AdbBridge.Task,
                    private val manager: AdbBridge.Manager, val args: List<String>) : Closeable {
    companion object { val sessions = ConcurrentHashMap<Int, AndroidMirror>() }
    private val main = Handler(Looper.getMainLooper())
    private val stopped = AtomicBoolean(false)
    private val started = AtomicBoolean(false)
    private val done = CountDownLatch(1)
    private val streams = CopyOnWriteArrayList<AdbStream>()
    private val inputWorker = Executors.newSingleThreadExecutor()
    private var control: DataOutputStream? = null
    private var code = 0
    @Volatile var screen: MirrorActivity? = null
    @Volatile var width = 1080
    @Volatile var height = 1920
    val video = "--no-video" !in args
    val audio = "--no-audio" !in args
    private var recording: Recorder? = null
    private fun value(name: String) = args.firstOrNull { it.startsWith("$name=") }?.substringAfter('=')
    private fun own(stream: AdbStream): AdbStream { streams.add(stream); checkActive(); return stream }
    private fun checkActive() { task.check(); if (stopped.get()) throw InterruptedIOException("投屏已停止") }
    fun await(): Int { done.await(); return code }
    fun start(surface: Surface?) {
        if (!started.compareAndSet(false, true)) return
        bridge.workers.execute {
            val path = "/data/local/tmp/mlink-scrcpy-${task.id}.jar"
            var audioFuture: Future<*>? = null
            try {
                val context = screen ?: throw IOException("投屏窗口已关闭")
                context.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                val server = File.createTempFile("mlink-scrcpy", ".jar", context.cacheDir)
                try {
                    context.assets.open("scrcpy-server").use { input -> server.outputStream().use { input.copyTo(it) } }
                    bridge.Sync(manager, task).use { it.push(server, path) }
                } finally { server.delete() }
                val options = mutableListOf("3.3.4", "scid=${task.id.toString(16)}", "log_level=warn",
                    "tunnel_forward=true", "send_device_meta=false", "send_dummy_byte=false",
                    "video=$video", "audio=$audio", "audio_codec=aac", "clipboard_autosync=false")
                value("--video-bit-rate")?.let { options.add("video_bit_rate=" + it.removeSuffix("M").toLong() * 1000000) }
                value("--max-size")?.let { options.add("max_size=$it") }
                value("--video-codec")?.let { options.add("video_codec=$it") }
                value("--video-source")?.let { options.add("video_source=$it") }
                value("--new-display")?.let { options.add("new_display=$it") }
                if ("--no-vd-system-decorations" in args) options.add("vd_system_decorations=false")
                if (value("--video-source") == "camera") options.add("control=false")
                val hasControl = value("--video-source") != "camera"
                val serverStream = own(manager.openStream("shell:CLASSPATH=${bridge.quote(path)} app_process / com.genymobile.scrcpy.Server " + options.joinToString(" ") { bridge.quote(it) }))
                bridge.workers.execute {
                    runCatching {
                        serverStream.openInputStream().bufferedReader().useLines { lines ->
                            lines.forEach { task.text("scrcpy: $it\n") }
                        }
                    }
                }
                val socket = "localabstract:scrcpy_${task.id.toString(16).padStart(8, '0')}"
                fun connect(): AdbStream {
                    var last: Exception? = null
                    repeat(80) {
                        checkActive()
                        try { return own(manager.openStream(socket)) }
                        catch (e: Exception) { last = e; Thread.sleep(100) }
                    }
                    throw IOException("无法连接 scrcpy 服务端", last)
                }
                val videoStream = if (video) connect() else null
                val audioStream = if (audio) connect() else null
                if (hasControl) {
                    val stream = connect()
                    control = DataOutputStream(stream.openOutputStream())
                    bridge.workers.execute {
                        runCatching { val buffer = ByteArray(8192); while (!stopped.get() && stream.openInputStream().read(buffer) > 0) { } }
                    }
                }
                if ("--turn-screen-off" in args && hasControl) send(byteArrayOf(10, 0))
                value("--start-app")?.let { packageName ->
                    // START_APP (16)，由服务端选择本次虚拟显示，而非错误启动在主显示上。
                    val bytes = packageName.toByteArray(Charsets.UTF_8)
                    require(bytes.size <= 255)
                    send(byteArrayOf(16, bytes.size.toByte()) + bytes)
                }
                val record = value("--record")
                if (record != null) {
                    val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_MOVIES), "MLink").apply { mkdirs() }
                    recording = Recorder(File(directory, File(record).name), video, audio)
                }
                if (audioStream != null) audioFuture = bridge.workers.submit {
                    try { decodeAudio(DataInputStream(audioStream.openInputStream())) }
                    catch (e: Exception) {
                        if (!stopped.get()) task.text("音频已停止：${e.message}\n")
                        recording?.disable("audio")
                        if (!video) close()
                    }
                }
                task.text("Android 投屏已连接\n")
                if (videoStream != null && surface != null) {
                    decodeVideo(DataInputStream(videoStream.openInputStream()), surface)
                } else {
                    while (!stopped.get() && audioFuture?.isDone == false) Thread.sleep(100)
                }
            } catch (e: Exception) {
                if (!stopped.get() && !task.cancelled.get()) {
                    code = 1
                    task.text("投屏失败：${e.message}\n")
                    main.post { screen?.showError(e.message ?: "投屏已断开") }
                }
            } finally {
                closeStreams()
                runCatching { audioFuture?.get(3, TimeUnit.SECONDS) }
                recording?.close()
                recording?.file?.takeIf { it.isFile && it.length() > 0 }?.let { task.text("录制已保存：${it.path}\n") }
                bridge.cleanup(manager, path)
                sessions.remove(task.id)
                inputWorker.shutdownNow()
                done.countDown()
                main.post { screen?.finish() }
            }
        }
    }
    private data class Packet(val bytes: ByteArray, val pts: Long, val config: Boolean, val key: Boolean)
    private fun packet(input: DataInputStream): Packet {
        checkActive()
        val flags = input.readLong()
        val size = input.readInt()
        require(size in 1..(16 * 1024 * 1024)) { "scrcpy 帧大小无效" }
        val bytes = ByteArray(size); input.readFully(bytes)
        return Packet(bytes, flags and 0x3fffffffffffffffL, flags < 0, flags and 0x4000000000000000L != 0L)
    }
    private fun decodeVideo(input: DataInputStream, surface: Surface) {
        val codec = input.readInt()
        require(codec != 0 && codec != 1) { "目标设备无法启动视频编码器" }
        width = input.readInt(); height = input.readInt()
        require(width in 1..16384 && height in 1..16384)
        val mime = if (codec == 0x68323635) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        val format = MediaFormat.createVideoFormat(mime, width, height)
        val decoder = MediaCodec.createDecoderByType(mime)
        val outputDone = AtomicBoolean(false)
        var outputFuture: Future<*>? = null
        try {
            decoder.configure(format, surface, null, 0); decoder.start()
            main.post { screen?.resizeVideo(width, height) }
            val info = MediaCodec.BufferInfo()
            fun drain() {
                while (true) {
                    val index = decoder.dequeueOutputBuffer(info, 1000)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val out = decoder.outputFormat
                        width = if (out.containsKey("crop-right")) out.getInteger("crop-right") - out.getInteger("crop-left") + 1 else out.getInteger(MediaFormat.KEY_WIDTH)
                        height = if (out.containsKey("crop-bottom")) out.getInteger("crop-bottom") - out.getInteger("crop-top") + 1 else out.getInteger(MediaFormat.KEY_HEIGHT)
                        main.post { screen?.resizeVideo(width, height) }
                    } else if (index >= 0) decoder.releaseOutputBuffer(index, true)
                    else break
                }
            }
            outputFuture = bridge.workers.submit {
                try { while (!outputDone.get() && !stopped.get()) drain() }
                catch (e: Exception) { if (!outputDone.get() && !stopped.get()) { task.text("视频解码失败：${e.message}\n"); code = 1; close() } }
            }
            while (!stopped.get()) {
                val packet = packet(input)
                if (packet.config) recording?.format("video", videoFormat(mime, packet.bytes))
                else recording?.write("video", packet.bytes, packet.pts, if (packet.key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                feed(decoder, packet) { checkActive() }
            }
        } finally {
            outputDone.set(true)
            runCatching { outputFuture?.get(2, TimeUnit.SECONDS) }
            runCatching { decoder.stop() }; decoder.release()
        }
    }
    private fun videoFormat(mime: String, bytes: ByteArray): MediaFormat {
        val format = MediaFormat.createVideoFormat(mime, width, height)
        if (mime == MediaFormat.MIMETYPE_VIDEO_HEVC) format.setByteBuffer("csd-0", ByteBuffer.wrap(bytes))
        else {
            val starts = mutableListOf<Int>()
            var i = 0
            while (i < bytes.size - 3) {
                if (bytes[i] == 0.toByte() && bytes[i + 1] == 0.toByte() &&
                    (bytes[i + 2] == 1.toByte() || (bytes[i + 2] == 0.toByte() && bytes[i + 3] == 1.toByte()))) {
                    starts.add(i); i += if (bytes[i + 2] == 1.toByte()) 3 else 4
                } else i++
            }
            starts.add(bytes.size)
            for (n in 0 until starts.size - 1) {
                val start = starts[n]; val header = start + if (bytes[start + 2] == 1.toByte()) 3 else 4
                when (bytes[header].toInt() and 31) {
                    7 -> format.setByteBuffer("csd-0", ByteBuffer.wrap(bytes.copyOfRange(start, starts[n + 1])))
                    8 -> format.setByteBuffer("csd-1", ByteBuffer.wrap(bytes.copyOfRange(start, starts[n + 1])))
                }
            }
        }
        return format
    }
    private fun feed(decoder: MediaCodec, packet: Packet, drain: () -> Unit) {
        while (!stopped.get()) {
            val index = decoder.dequeueInputBuffer(10000)
            if (index < 0) { drain(); continue }
            val buffer = requireNotNull(decoder.getInputBuffer(index))
            require(packet.bytes.size <= buffer.capacity()) { "编码帧超出解码器缓冲区，请降低码率或分辨率" }
            buffer.clear(); buffer.put(packet.bytes)
            decoder.queueInputBuffer(index, 0, packet.bytes.size, packet.pts,
                if (packet.config) MediaCodec.BUFFER_FLAG_CODEC_CONFIG else 0)
            return
        }
    }
    private fun decodeAudio(input: DataInputStream) {
        val codec = input.readInt()
        if (codec == 0 || codec == 1) { recording?.disable("audio"); if (!video) close(); return }
        require(codec == 0x00616163) { "未识别的音频编码" }
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, 48000, 2)
        val decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        var track: AudioTrack? = null
        try {
            decoder.configure(format, null, null, 0); decoder.start()
            val info = MediaCodec.BufferInfo()
            fun drain() {
                while (true) {
                    val index = decoder.dequeueOutputBuffer(info, 1000)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val out = decoder.outputFormat
                        val channels = if (out.getInteger(MediaFormat.KEY_CHANNEL_COUNT) == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
                        val rate = out.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        track?.release()
                        track = AudioTrack(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build(),
                            AudioFormat.Builder().setSampleRate(rate).setChannelMask(channels).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build(),
                            AudioTrack.getMinBufferSize(rate, channels, AudioFormat.ENCODING_PCM_16BIT).coerceAtLeast(16384),
                            AudioTrack.MODE_STREAM, AudioManager.AUDIO_SESSION_ID_GENERATE).apply { play() }
                    } else if (index >= 0) {
                        decoder.getOutputBuffer(index)?.let { buffer ->
                            buffer.position(info.offset); buffer.limit(info.offset + info.size)
                            while (buffer.hasRemaining() && !stopped.get()) {
                                val written = track?.write(buffer, buffer.remaining(), AudioTrack.WRITE_BLOCKING) ?: break
                                if (written < 0) throw IOException("音频输出失败：$written")
                            }
                        }
                        decoder.releaseOutputBuffer(index, false)
                    } else break
                }
            }
            while (!stopped.get()) {
                val packet = packet(input)
                if (packet.config) {
                    val recordedFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, 48000, 2)
                    recordedFormat.setByteBuffer("csd-0", ByteBuffer.wrap(packet.bytes))
                    recording?.format("audio", recordedFormat)
                } else recording?.write("audio", packet.bytes, packet.pts, 0)
                feed(decoder, packet, ::drain)
                drain()
            }
        } finally { runCatching { track?.stop() }; track?.release(); runCatching { decoder.stop() }; decoder.release() }
    }
    fun send(bytes: ByteArray) {
        if (stopped.get() || inputWorker.isShutdown) return
        runCatching { inputWorker.execute { runCatching { synchronized(this) { control?.write(bytes); control?.flush() } } } }
    }
    fun touch(action: Int, pointer: Int, x: Int, y: Int, pressure: Float) {
        val bytes = ByteBuffer.allocate(32).put(2).put(action.toByte()).putLong(pointer.toLong())
            .putInt(x.coerceIn(0, width - 1)).putInt(y.coerceIn(0, height - 1))
            .putShort(width.toShort()).putShort(height.toShort())
            .putShort((pressure.coerceIn(0f, 1f) * 65535).toInt().toShort()).putInt(0).putInt(0).array()
        send(bytes)
    }
    fun key(code: Int, action: Int = 0, meta: Int = 0) {
        send(ByteBuffer.allocate(14).put(0).put(action.toByte()).putInt(code).putInt(0).putInt(meta).array())
    }
    fun text(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        if (bytes.size <= 4096) send(ByteBuffer.allocate(bytes.size + 14).put(9).putLong(0).put(1).putInt(bytes.size).put(bytes).array())
    }
    private fun closeStreams() {
        stopped.set(true)
        streams.forEach { runCatching { it.close() } }
        streams.clear()
    }
    override fun close() {
        closeStreams()
        if (!started.get()) { sessions.remove(task.id); inputWorker.shutdownNow(); done.countDown() }
    }
    private class Recorder(val file: File, video: Boolean, audio: Boolean) : Closeable {
        private val expected = mutableSetOf<String>().apply { if (video) add("video"); if (audio) add("audio") }
        private val muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        private val tracks = mutableMapOf<String, Int>()
        private val pending = mutableListOf<Triple<String, ByteArray, MediaCodec.BufferInfo>>()
        private var running = false
        private var closed = false
        private var origin = -1L
        private var pendingBytes = 0
        @Synchronized fun disable(name: String) { expected.remove(name); begin() }
        @Synchronized fun format(name: String, format: MediaFormat) {
            if (closed || tracks.containsKey(name)) return
            tracks[name] = muxer.addTrack(format); begin()
        }
        private fun begin() {
            if (closed || running || expected.isEmpty() || !tracks.keys.containsAll(expected)) return
            muxer.start(); running = true
            for ((name, bytes, info) in pending) tracks[name]?.let { muxer.writeSampleData(it, ByteBuffer.wrap(bytes), info) }
            pending.clear(); pendingBytes = 0
        }
        @Synchronized fun write(name: String, bytes: ByteArray, pts: Long, flags: Int) {
            if (closed) return
            if (origin < 0) origin = pts
            val info = MediaCodec.BufferInfo().apply { set(0, bytes.size, (pts - origin).coerceAtLeast(0), flags) }
            if (running) tracks[name]?.let { muxer.writeSampleData(it, ByteBuffer.wrap(bytes), info) }
            else {
                if (pendingBytes + bytes.size > 16 * 1024 * 1024) throw IOException("录制初始化超时")
                pending.add(Triple(name, bytes, info)); pendingBytes += bytes.size
            }
        }
        @Synchronized override fun close() {
            if (closed) return
            closed = true
            if (running) runCatching { muxer.stop() }
            muxer.release()
            if (!running) file.delete()
        }
    }
}
