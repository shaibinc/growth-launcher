package com.shaibin.growth_launcher

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.provider.MediaStore
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.app.role.RoleManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Calendar

/**
 * Android side of the launcher: lists apps, launches them, and reads UsageStatsManager.
 * Flutter talks to it over the "growth_launcher/native" method channel.
 */
class MainActivity : FlutterActivity() {
    private val channel = "growth_launcher/native"

    // Draw Flutter over the phone's wallpaper, like a real home screen.
    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    private fun isDefaultHome(): Boolean {
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val res = packageManager.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
        return res?.activityInfo?.packageName == packageName
    }

    /** Ask Android to make this the default Home app (system dialog on Android 10+). */
    private fun requestDefaultHome() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val rm = getSystemService(RoleManager::class.java)
            if (rm != null && rm.isRoleAvailable(RoleManager.ROLE_HOME) && !rm.isRoleHeld(RoleManager.ROLE_HOME)) {
                @Suppress("DEPRECATION")
                startActivityForResult(rm.createRequestRoleIntent(RoleManager.ROLE_HOME), 4242)
                return
            }
        }
        startActivity(Intent(Settings.ACTION_HOME_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getInstalledApps" -> Thread { // icons are slow; keep them off the UI thread
                        val apps = installedApps()
                        runOnUiThread { result.success(apps) }
                    }.start()
                    "launchApp" -> {
                        val pkg = call.argument<String>("packageName")!!
                        val intent = packageManager.getLaunchIntentForPackage(pkg)
                        if (intent == null) result.error("NOT_FOUND", "No launch intent for $pkg", null)
                        else { startActivity(intent); result.success(null) }
                    }
                    "hasUsagePermission" -> result.success(hasUsagePermission())
                    "openUsageSettings" -> {
                        startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    "isDefaultHome" -> result.success(isDefaultHome())
                    "requestDefaultHome" -> { requestDefaultHome(); result.success(null) }
                    "openHomeSettings" -> {
                        startActivity(Intent(Settings.ACTION_HOME_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    "getUsageToday" -> result.success(usageToday())
                    "getUsageRange" -> {
                        val days = (call.argument<Int>("days") ?: 7).coerceIn(1, 30)
                        Thread { // a week of events can take a moment; keep it off the UI thread
                            val start = startOfToday() - (days - 1) * 86_400_000L
                            val mins = if (!hasUsagePermission()) emptyMap()
                                else foregroundMs(start, System.currentTimeMillis()).first
                                    .mapValues { (it.value / 60000L).toInt() }
                            runOnUiThread { result.success(mins) }
                        }.start()
                    }
                    "getMinutesSince" -> {
                        val pkg = call.argument<String>("packageName")!!
                        val since = (call.argument<Number>("since") ?: 0L).toLong()
                        val ms = if (hasUsagePermission()) foregroundMs(since, System.currentTimeMillis()).first[pkg] ?: 0L else 0L
                        result.success((ms / 60000L).toInt())
                    }
                    "canOpenDigitalWellbeing" -> result.success(digitalWellbeingIntent() != null)
                    "openDigitalWellbeing" -> {
                        val i = digitalWellbeingIntent()
                        if (i == null) result.error("NOT_FOUND", "Digital Wellbeing not available", null)
                        else { startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); result.success(null) }
                    }
                    "getDockApps" -> Thread {
                        val apps = dockApps()
                        runOnUiThread { result.success(apps) }
                    }.start()
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("NATIVE_ERROR", e.message, null)
            }
        }
    }

    private fun installedApps(): List<Map<String, Any?>> {
        val pm = packageManager
        val main = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(main, 0)
            .filter { it.activityInfo.packageName != packageName }
            .distinctBy { it.activityInfo.packageName }
            .map {
                mapOf(
                    "packageName" to it.activityInfo.packageName,
                    "label" to it.loadLabel(pm).toString(),
                    "icon" to drawableToPng(it.loadIcon(pm)),
                )
            }
    }

    /** The phone's own default apps for the dock: dialer, camera, WhatsApp, messages, browser. */
    private fun dockApps(): List<Map<String, Any?>> {
        val pm = packageManager
        fun byIntent(i: Intent): String? =
            pm.resolveActivity(i, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
                ?.takeIf { it != "android" && pm.getLaunchIntentForPackage(it) != null }
        fun installed(pkg: String) = pm.getLaunchIntentForPackage(pkg) != null

        val slots = listOf(
            "phone" to byIntent(Intent(Intent.ACTION_DIAL)),
            "camera" to byIntent(Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)),
            "whatsapp" to listOf("com.whatsapp", "com.whatsapp.w4b").firstOrNull { installed(it) },
            "messages" to byIntent(Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:"))),
            "browser" to byIntent(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com"))),
        )
        return slots.mapNotNull { (role, pkg) ->
            if (pkg == null) return@mapNotNull null
            try {
                val info = pm.getApplicationInfo(pkg, 0)
                mapOf(
                    "role" to role,
                    "packageName" to pkg,
                    "label" to pm.getApplicationLabel(info).toString(),
                    "icon" to drawableToPng(pm.getApplicationIcon(pkg)),
                )
            } catch (_: PackageManager.NameNotFoundException) { null }
        }
    }

    private fun drawableToPng(d: Drawable, size: Int = 96): ByteArray {
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(canvas)
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    private fun hasUsagePermission(): Boolean {
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** Digital Wellbeing's dashboard (where app timers live), or null if this phone has none. */
    private fun digitalWellbeingIntent(): Intent? {
        val pm = packageManager
        val settings = Intent("android.settings.DIGITAL_WELLBEING")
        if (settings.resolveActivity(pm) != null) return settings
        return pm.getLaunchIntentForPackage("com.google.android.apps.wellbeing")
    }

    private fun startOfToday(): Long = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    /**
     * Foreground time per package between [start] and [end] from resume/pause events
     * (more accurate than queryUsageStats buckets), plus last-used times and screen unlocks.
     */
    private fun foregroundMs(start: Long, end: Long): Triple<Map<String, Long>, Map<String, Long>, Int> {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usm.queryEvents(start, end)
        val e = UsageEvents.Event()
        val openedAt = HashMap<String, Long>()
        val totalMs = HashMap<String, Long>()
        val lastUsed = HashMap<String, Long>()
        var unlocks = 0
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            val pkg = e.packageName ?: continue
            when (e.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> openedAt[pkg] = e.timeStamp
                UsageEvents.Event.ACTIVITY_PAUSED -> {
                    openedAt.remove(pkg)?.let { totalMs[pkg] = (totalMs[pkg] ?: 0L) + (e.timeStamp - it) }
                    lastUsed[pkg] = e.timeStamp
                }
                UsageEvents.Event.KEYGUARD_HIDDEN -> unlocks++
            }
        }
        // Apps still in the foreground right now.
        openedAt.forEach { (pkg, t) -> totalMs[pkg] = (totalMs[pkg] ?: 0L) + (end - t) }
        totalMs.remove(packageName)
        return Triple(totalMs, lastUsed, unlocks)
    }

    /** Foreground minutes per app since local midnight, plus screen unlocks. */
    private fun usageToday(): Map<String, Any> {
        if (!hasUsagePermission()) return mapOf("apps" to emptyList<Any>(), "unlocks" to 0)
        val (totalMs, lastUsed, unlocks) = foregroundMs(startOfToday(), System.currentTimeMillis())
        val pm = packageManager
        val apps = totalMs.map { (pkg, ms) ->
            val label = try {
                pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
            } catch (_: PackageManager.NameNotFoundException) { pkg }
            mapOf(
                "packageName" to pkg,
                "label" to label,
                "minutes" to (ms / 60000L).toInt(),
                "lastUsed" to lastUsed[pkg],
            )
        }
        return mapOf("apps" to apps, "unlocks" to unlocks)
    }
}
