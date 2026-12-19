#!/usr/bin/env bash
# Generates the Android project around index.html. Run from the repo root.
set -e
mkdir -p '.'
cat > '.gitignore' <<'__EOF__'
build/
.gradle/
local.properties
*.iml
.idea/
__EOF__
mkdir -p '.'
cat > 'README.md' <<'__EOF__'
# Study Plan (Android)

Offline spaced-revision study planner. The app is one HTML file wrapped in an Android WebView.

- App: `app/src/main/assets/index.html`
- Native bridge and reminder: `app/src/main/java/com/hailu/studyplan/`

## Build the APK on GitHub
1. Push this folder to a GitHub repo on branch `main`.
2. Open Actions > Build APK (it also runs on every push).
3. Download the artifact `StudyPlan-debug-apk` and install `app-debug.apk`.

## Notes
- Data is stored on the phone only. Use Settings > Share backup now and then.
- Daily reminder: Settings > Reminder. Android 13+ asks for notification permission.
- To change the app, edit `index.html` and push again.
__EOF__
mkdir -p '.'
cat > 'build.gradle' <<'__EOF__'
plugins {
    id 'com.android.application' version '8.5.2' apply false
    id 'org.jetbrains.kotlin.android' version '1.9.24' apply false
}
__EOF__
mkdir -p '.'
cat > 'gradle.properties' <<'__EOF__'
org.gradle.jvmargs=-Xmx2g
android.useAndroidX=true
__EOF__
mkdir -p '.'
cat > 'settings.gradle' <<'__EOF__'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "StudyPlan"
include ':app'
__EOF__
mkdir -p 'app'
cat > 'app/build.gradle' <<'__EOF__'
plugins {
    id 'com.android.application'
    id 'org.jetbrains.kotlin.android'
}
android {
    namespace 'com.hailu.studyplan'
    compileSdk 34
    defaultConfig {
        applicationId 'com.hailu.studyplan'
        minSdk 26
        targetSdk 34
        versionCode 1
        versionName '2.0'
    }
    buildTypes {
        release { minifyEnabled false }
    }
    compileOptions { sourceCompatibility JavaVersion.VERSION_17; targetCompatibility JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = '17' }
}
dependencies {
    implementation 'androidx.webkit:webkit:1.11.0'
    implementation 'androidx.core:core-ktx:1.13.1'
}
__EOF__
mkdir -p 'app/src/main'
cat > 'app/src/main/AndroidManifest.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
        <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />

    <application
        android:allowBackup="true"
        android:icon="@mipmap/ic_launcher"
        android:label="Study Plan"
        android:theme="@style/Theme.StudyPlan">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:configChanges="orientation|screenSize|keyboardHidden|uiMode"
            android:windowSoftInputMode="adjustResize">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <receiver android:name=".ReminderReceiver" android:exported="false" />
        <receiver android:name=".BootReceiver" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
            </intent-filter>
        </receiver>
    </application>
</manifest>
__EOF__
mkdir -p 'app/src/main/java/com/hailu/studyplan'
cat > 'app/src/main/java/com/hailu/studyplan/MainActivity.kt' <<'__EOF__'
package com.hailu.studyplan

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import androidx.webkit.WebViewAssetLoader
import androidx.webkit.WebViewClientCompat

class MainActivity : Activity() {
    private lateinit var web: WebView
    private var fileCb: ValueCallback<Array<Uri>>? = null
    private val FILE_REQ = 41

    // Methods the page calls as window.Android.*
    inner class Bridge {
        @JavascriptInterface fun setBars(color: String, dark: Boolean) = runOnUiThread {
            try {
                val c = Color.parseColor(color)
                window.statusBarColor = c
                window.navigationBarColor = c
                var f = window.decorView.systemUiVisibility
                f = if (dark) f and View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv() else f or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
                window.decorView.systemUiVisibility = f
            } catch (_: Exception) {}
        }
        @JavascriptInterface fun share(title: String, text: String) = runOnUiThread {
            val i = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"; putExtra(Intent.EXTRA_SUBJECT, title); putExtra(Intent.EXTRA_TEXT, text)
            }
            startActivity(Intent.createChooser(i, title))
        }
        @JavascriptInterface fun setReminder(on: Boolean, hour: Int, minute: Int) {
            Reminder.prefs(this@MainActivity).edit().putBoolean("on", on).putInt("h", hour).putInt("m", minute).apply()
            Reminder.schedule(applicationContext)
            if (on && Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                runOnUiThread { requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 42) }
            }
        }
        @JavascriptInterface fun setForecast(json: String) {
            Reminder.prefs(this@MainActivity).edit().putString("fc", json).apply()
        }
        @JavascriptInterface fun copy(text: String) = runOnUiThread {
            (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                .setPrimaryClip(ClipData.newPlainText("Study Plan", text))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Serve assets over https so localStorage is stable across launches
        val loader = WebViewAssetLoader.Builder()
            .addPathHandler("/assets/", WebViewAssetLoader.AssetsPathHandler(this)).build()
        web = WebView(this)
        setContentView(web)
        web.settings.apply { javaScriptEnabled = true; domStorageEnabled = true; allowFileAccess = false }
        web.addJavascriptInterface(Bridge(), "Android")
        web.webViewClient = object : WebViewClientCompat() {
            override fun shouldInterceptRequest(v: WebView, r: android.webkit.WebResourceRequest) = loader.shouldInterceptRequest(r.url)
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(w: WebView, cb: ValueCallback<Array<Uri>>, p: FileChooserParams): Boolean {
                fileCb?.onReceiveValue(null); fileCb = cb
                return try {
                    startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"
                    }, FILE_REQ); true
                } catch (e: Exception) { fileCb = null; false }
            }
        }
        if (savedInstanceState != null) web.restoreState(savedInstanceState)
        else web.loadUrl("https://appassets.androidplatform.net/assets/index.html")
    }

    override fun onActivityResult(req: Int, res: Int, data: Intent?) {
        super.onActivityResult(req, res, data)
        if (req == FILE_REQ) {
            fileCb?.onReceiveValue(if (res == RESULT_OK && data?.data != null) arrayOf(data.data!!) else null)
            fileCb = null
        }
    }

    override fun onSaveInstanceState(out: Bundle) { super.onSaveInstanceState(out); web.saveState(out) }
    override fun onPause() { web.evaluateJavascript("window.__pause&&window.__pause()", null); super.onPause() }
    override fun onResume() { super.onResume(); web.evaluateJavascript("window.__resume&&window.__resume()", null) }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        web.evaluateJavascript("(window.__back&&window.__back())===true") { r ->
            if (r != "true") finish()
        }
    }
}
__EOF__
mkdir -p 'app/src/main/java/com/hailu/studyplan'
cat > 'app/src/main/java/com/hailu/studyplan/Reminder.kt' <<'__EOF__'
package com.hailu.studyplan

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.temporal.ChronoUnit
import java.util.Calendar

object Reminder {
    private const val CHANNEL = "reviews"
    private const val REQ = 7

    fun prefs(c: Context): SharedPreferences = c.getSharedPreferences("reminder", Context.MODE_PRIVATE)

    private fun pending(c: Context): PendingIntent = PendingIntent.getBroadcast(
        c, REQ, Intent(c, ReminderReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    /** (Re)schedules the next daily alarm, or cancels it when the reminder is off. */
    fun schedule(c: Context) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pending(c))
        val p = prefs(c)
        if (!p.getBoolean("on", false)) return
        val cal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, p.getInt("h", 8))
            set(Calendar.MINUTE, p.getInt("m", 0))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (timeInMillis <= System.currentTimeMillis() + 1000) add(Calendar.DAY_OF_YEAR, 1)
        }
        // Inexact on purpose: needs no special permission, and a quiet reminder can drift a few minutes.
        am.setAndAllowWhileIdle(AlarmManager.RTC, cal.timeInMillis, pending(c))
    }

    /** Reviews due today, from the forecast the web app last pushed. The study day starts at 04:00. */
    private fun dueToday(c: Context): Int {
        val raw = prefs(c).getString("fc", null) ?: return 0
        return try {
            val j = JSONObject(raw)
            val arr = j.getJSONArray("c")
            if (arr.length() == 0) return 0
            val start = LocalDate.parse(j.getString("start"))
            val today = LocalDateTime.now().minusHours(4).toLocalDate()
            val idx = ChronoUnit.DAYS.between(start, today).toInt().coerceIn(0, arr.length() - 1)
            arr.getInt(idx)
        } catch (e: Exception) { 0 }
    }

    fun notifyDue(c: Context) {
        val n = dueToday(c)
        if (n <= 0) return
        val nm = c.getSystemService(NotificationManager::class.java)
        if (!nm.areNotificationsEnabled()) return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Daily review reminder", NotificationManager.IMPORTANCE_LOW)
                .apply { setSound(null, null); enableVibration(false) }
        )
        val open = PendingIntent.getActivity(
            c, 0, Intent(c, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val note = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_notif)
            .setContentTitle("Study Plan")
            .setContentText(if (n == 1) "1 review due today" else "$n reviews due today")
            .setContentIntent(open)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
        nm.notify(1, note)
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        Reminder.notifyDue(c)
        Reminder.schedule(c)
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        if (i.action == Intent.ACTION_BOOT_COMPLETED) Reminder.schedule(c)
    }
}
__EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_launcher_foreground.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#FFFFFF" android:pathData="M30,30h48a4,4 0 0 1 4,4v40a4,4 0 0 1 -4,4H30a4,4 0 0 1 -4,-4V34a4,4 0 0 1 4,-4z"/>
    <path android:fillColor="#0B6E8A" android:pathData="M32,42h44v2H32z"/>
    <path android:strokeColor="#0B6E8A" android:strokeWidth="4" android:strokeLineCap="round" android:strokeLineJoin="round" android:pathData="M44,60l7,7l13,-13"/>
</vector>
__EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_notif.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">
    <path android:fillColor="#FFFFFF" android:pathData="M5,4h14a2,2 0 0 1 2,2v12a2,2 0 0 1 -2,2H5a2,2 0 0 1 -2,-2V6a2,2 0 0 1 2,-2zM9.5,16.5l-3.5,-3.5l1.4,-1.4l2.1,2.1l5.6,-5.6l1.4,1.4z"/>
</vector>
__EOF__
mkdir -p 'app/src/main/res/mipmap-anydpi-v26'
cat > 'app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_bg"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
</adaptive-icon>
__EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/colors.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_bg">#0B6E8A</color>
</resources>
__EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/styles.xml' <<'__EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="Theme.StudyPlan" parent="android:Theme.Material.Light.NoActionBar">
        <item name="android:windowBackground">@color/ic_bg</item>
    </style>
</resources>
__EOF__
mkdir -p app/src/main/assets && cp index.html app/src/main/assets/index.html
