package io.github.ccch1mneyyy.dsh_app.paseo

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController

/**
 * Pure-Android mode chooser shown on cold launcher opens (zero Flutter / dsh-web overhead):
 * lets the person choose between full DSH-Go ("重启动") or lightweight Paseo-only mode ("轻启动"),
 * while transparently passing straight through to MainActivity whenever DSH-Go is already running.
 */
class ModeChooserActivity : Activity() {

    private lateinit var statusBadge: TextView
    private lateinit var paseoTitle: TextView
    private lateinit var paseoSubtitle: TextView
    private lateinit var stopCard: LinearLayout
    private lateinit var errorText: TextView

    private val listener = PaseoLiteService.Listener { snap ->
        render(snap)
        if (snap.state == PaseoLiteService.State.RUNNING && waitingForPaseo) {
            waitingForPaseo = false
            finish()
        }
    }

    private var waitingForPaseo = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val forceShow = intent?.getBooleanExtra(EXTRA_FORCE_SHOW, false) == true
        if (!forceShow && isDshRunning()) {
            openDshMain()
            return
        }

        window.statusBarColor = Color.parseColor("#0B0F19")
        window.navigationBarColor = Color.parseColor("#0B0F19")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }

        setContentView(buildUi())
        render(PaseoLiteService.snapshot())
    }

    override fun onStart() {
        super.onStart()
        PaseoLiteService.addListener(listener)
        render(PaseoLiteService.snapshot())
    }

    override fun onStop() {
        PaseoLiteService.removeListener(listener)
        super.onStop()
    }

    private fun isDshRunning(): Boolean {
        val phase = runCatching { RuntimeController.get(applicationContext).phase }.getOrNull()
        return phase == RuntimeController.Phase.RUNNING || phase == RuntimeController.Phase.STARTING
    }

    private fun openDshMain() {
        if (PaseoLiteService.currentState != PaseoLiteService.State.STOPPED) {
            PaseoLiteService.onDshTakingOver(this)
        }
        val forward = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        startActivity(forward)
        finish()
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private fun buildUi(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#0B0F19"))
            setPadding(dp(24), dp(48), dp(24), dp(36))
        }

        val header = TextView(this).apply {
            text = "DSH-贰号机"
            setTextColor(Color.parseColor("#F1F5F9"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 26f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }
        root.addView(header)

        statusBadge = TextView(this).apply {
            setTextColor(Color.parseColor("#94A3B8"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(6), dp(12), dp(6))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(8)
                bottomMargin = dp(28)
            }
        }
        root.addView(statusBadge)

        // Card 1: Full DSH-Go
        val dshCard = makeCard(
            bgColor = "#162033",
            strokeColor = "#2B3B59",
            title = "进入 DSH-Go（完整模式）",
            subtitle = "启动 DSH 完整界面与全部插件，也可在里面拉起 Paseo",
            titleColor = "#F8FAFC",
        ) {
            openDshMain()
        }
        root.addView(dshCard)

        // Card 2: Lightweight Paseo Mode
        val paseoCard = makeCard(
            bgColor = "#1B1836",
            strokeColor = "#6366F1",
            title = "轻启动 Paseo（含手机操控）",
            subtitle = "跳过 dsh web 省内存 · 自动锁美国 AI · 直达官方 Paseo",
            titleColor = "#E0E7FF",
        ) {
            val st = PaseoLiteService.currentState
            if (st == PaseoLiteService.State.RUNNING) {
                PaseoLiteService.openPaseoApp(this)
                finish()
            } else if (st != PaseoLiteService.State.STARTING) {
                waitingForPaseo = true
                PaseoLiteService.start(this, openPaseo = true)
            }
        }
        paseoTitle = paseoCard.getChildAt(0) as TextView
        paseoSubtitle = paseoCard.getChildAt(1) as TextView
        root.addView(paseoCard)

        // Card 3: Stop Paseo Lite (only visible when Paseo Lite is active)
        stopCard = makeCard(
            bgColor = "#2A151B",
            strokeColor = "#9F1239",
            title = "一键停止 Paseo 轻启动",
            subtitle = "关闭 Paseo、agy 与手机操控桥，释放后台内存与电量",
            titleColor = "#FFE4E6",
        ) {
            waitingForPaseo = false
            PaseoLiteService.stop(this)
        }
        root.addView(stopCard)

        errorText = TextView(this).apply {
            setTextColor(Color.parseColor("#FDA4AF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            gravity = Gravity.CENTER
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(12)
            }
        }
        root.addView(errorText)

        val hint = TextView(this).apply {
            text = "提示：轻启动运行后可在系统通知栏随时点击「一键停止」"
            setTextColor(Color.parseColor("#64748B"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(20)
            }
        }
        root.addView(hint)

        return root
    }

    private fun makeCard(
        bgColor: String,
        strokeColor: String,
        title: String,
        subtitle: String,
        titleColor: String,
        onClick: () -> Unit,
    ): LinearLayout {
        val bg = GradientDrawable().apply {
            setColor(Color.parseColor(bgColor))
            cornerRadius = dp(16).toFloat()
            setStroke(dp(1), Color.parseColor(strokeColor))
        }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = bg
            setPadding(dp(20), dp(18), dp(20), dp(18))
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(14)
            }
            addView(TextView(this@ModeChooserActivity).apply {
                text = title
                setTextColor(Color.parseColor(titleColor))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
                typeface = Typeface.DEFAULT_BOLD
            })
            addView(TextView(this@ModeChooserActivity).apply {
                text = subtitle
                setTextColor(Color.parseColor("#94A3B8"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(6)
                }
            })
            setOnClickListener { onClick() }
        }
    }

    private fun render(snap: PaseoLiteService.Snapshot) {
        when (snap.state) {
            PaseoLiteService.State.STOPPED -> {
                statusBadge.text = "当前后台空闲 · 请选择启动方式"
                statusBadge.setTextColor(Color.parseColor("#94A3B8"))
                paseoTitle.text = "轻启动 Paseo（含手机操控）"
                paseoSubtitle.text = "跳过 dsh web 省内存 · 自动锁美国 AI · 直达官方 Paseo"
                stopCard.visibility = View.GONE
                errorText.visibility = View.GONE
            }
            PaseoLiteService.State.STARTING -> {
                statusBadge.text = "正在轻启动 Paseo… ${snap.clashNote}"
                statusBadge.setTextColor(Color.parseColor("#A5B4FC"))
                paseoTitle.text = "正在拉起 Paseo 守护与手机操控桥…"
                paseoSubtitle.text = "就绪后将自动跳转到官方 Paseo App"
                stopCard.visibility = View.VISIBLE
                errorText.visibility = View.GONE
            }
            PaseoLiteService.State.RUNNING -> {
                val extra = if (snap.clashNote.isNotEmpty()) " · ${snap.clashNote}" else ""
                statusBadge.text = "Paseo 轻启动运行中$extra"
                statusBadge.setTextColor(Color.parseColor("#6EE7B7"))
                paseoTitle.text = "打开 Paseo 原生 App"
                paseoSubtitle.text = "后台与手机操控桥已就绪（未启动 dsh web）"
                stopCard.visibility = View.VISIBLE
                errorText.visibility = View.GONE
            }
            PaseoLiteService.State.ERROR -> {
                statusBadge.text = "Paseo 轻启动未运行"
                statusBadge.setTextColor(Color.parseColor("#FDA4AF"))
                paseoTitle.text = "重试轻启动 Paseo"
                paseoSubtitle.text = "跳过 dsh web 省内存 · 保留手机操控 · 自动锁美国 AI"
                stopCard.visibility = View.GONE
                errorText.text = snap.error ?: "启动失败"
                errorText.visibility = View.VISIBLE
            }
        }
    }

    companion object {
        const val EXTRA_FORCE_SHOW = "force_show_chooser"
    }
}
