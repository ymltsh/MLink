package com.example.code

import android.app.Activity
import android.app.AlertDialog
import android.graphics.Color
import android.os.Bundle
import android.view.*
import android.widget.*

class MirrorActivity : Activity(), SurfaceHolder.Callback {
    private var session: AndroidMirror? = null
    private lateinit var surface: SurfaceView
    private lateinit var stage: FrameLayout
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val mirror = AndroidMirror.sessions[intent.getIntExtra("session", -1)]
        if (mirror == null) { finish(); return }
        session = mirror; mirror.screen = this
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.BLACK) }
        stage = FrameLayout(this)
        surface = SurfaceView(this)
        stage.addView(surface, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        root.addView(stage, LinearLayout.LayoutParams(-1, 0, 1f))
        if (!mirror.video) stage.addView(TextView(this).apply { text = "正在传输设备音频"; setTextColor(Color.WHITE); gravity = Gravity.CENTER }, FrameLayout.LayoutParams(-1, -1))
        val controls = LinearLayout(this)
        fun button(title: String, action: () -> Unit) {
            controls.addView(Button(this).apply { text = title; setOnClickListener { action() } }, LinearLayout.LayoutParams(0, -2, 1f))
        }
        button("返回") { mirror.key(KeyEvent.KEYCODE_BACK); mirror.key(KeyEvent.KEYCODE_BACK, 1) }
        button("主页") { mirror.key(KeyEvent.KEYCODE_HOME); mirror.key(KeyEvent.KEYCODE_HOME, 1) }
        button("任务") { mirror.key(KeyEvent.KEYCODE_APP_SWITCH); mirror.key(KeyEvent.KEYCODE_APP_SWITCH, 1) }
        button("输入") {
            val input = EditText(this)
            AlertDialog.Builder(this).setTitle("发送文字").setView(input)
                .setPositiveButton("发送") { _, _ -> mirror.text(input.text.toString()) }.setNegativeButton("取消", null).show()
        }
        button("结束") { finish() }
        root.addView(controls)
        setContentView(root)
        surface.holder.addCallback(this)
        surface.setOnTouchListener { view, event ->
            val action = event.actionMasked
            val index = event.actionIndex
            fun send(i: Int, action: Int) = mirror.touch(action, event.getPointerId(i),
                (event.getX(i) * mirror.width / view.width.coerceAtLeast(1)).toInt(),
                (event.getY(i) * mirror.height / view.height.coerceAtLeast(1)).toInt(), event.getPressure(i))
            when (action) {
                MotionEvent.ACTION_MOVE -> for (i in 0 until event.pointerCount) send(i, MotionEvent.ACTION_MOVE)
                MotionEvent.ACTION_POINTER_DOWN -> send(index, MotionEvent.ACTION_DOWN)
                MotionEvent.ACTION_POINTER_UP -> send(index, MotionEvent.ACTION_UP)
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP -> send(index, action)
                MotionEvent.ACTION_CANCEL -> for (i in 0 until event.pointerCount) send(i, MotionEvent.ACTION_UP)
            }
            if (action == MotionEvent.ACTION_UP) view.performClick()
            true
        }
        stage.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> resizeVideo(mirror.width, mirror.height) }
    }
    fun resizeVideo(width: Int, height: Int) {
        if (stage.width == 0 || stage.height == 0) return
        val ratio = minOf(stage.width.toFloat() / width, stage.height.toFloat() / height)
        val w = (width * ratio).toInt().coerceAtLeast(1)
        val h = (height * ratio).toInt().coerceAtLeast(1)
        if (surface.layoutParams.width != w || surface.layoutParams.height != h) surface.layoutParams = FrameLayout.LayoutParams(w, h, Gravity.CENTER)
    }
    fun showError(message: String) { Toast.makeText(this, message, Toast.LENGTH_LONG).show() }
    override fun surfaceCreated(holder: SurfaceHolder) { session?.start(if (session?.video == true) holder.surface else null) }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) { }
    override fun surfaceDestroyed(holder: SurfaceHolder) { session?.let { it.bridge.workers.execute { it.close() } } }
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) return super.onKeyDown(keyCode, event)
        session?.key(keyCode, 0, event.metaState)
        return true
    }
    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) return super.onKeyUp(keyCode, event)
        session?.key(keyCode, 1, event.metaState)
        return true
    }
    override fun onDestroy() {
        session?.let { mirror ->
            mirror.screen = null
            if (!mirror.bridge.workers.isShutdown) mirror.bridge.workers.execute { mirror.close() }
        }
        super.onDestroy()
    }
}
