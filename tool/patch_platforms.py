#!/usr/bin/env python3
"""Réglages natifs : réseau HTTP, Android TV, nom de l'app, iOS 13+."""
import os, re, shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = "IPTV Player"

# ---------------- Android
man = os.path.join(ROOT, "android/app/src/main/AndroidManifest.xml")
s = open(man, encoding="utf-8").read()
if "android.permission.INTERNET" not in s:
    s = s.replace("<application", '<uses-permission android:name="android.permission.INTERNET"/>\n'
                  '    <uses-feature android:name="android.software.leanback" android:required="false"/>\n'
                  '    <uses-feature android:name="android.hardware.touchscreen" android:required="false"/>\n'
                  "    <application", 1)
s = re.sub(r'android:label="[^"]*"', f'android:label="{APP}"', s, count=1)
if "usesCleartextTraffic" not in s:
    s = s.replace("<application", '<application\n        android:usesCleartextTraffic="true"\n        android:banner="@drawable/tv_banner"', 1)
if "LEANBACK_LAUNCHER" not in s:
    s = s.replace('<category android:name="android.intent.category.LAUNCHER"/>',
                  '<category android:name="android.intent.category.LAUNCHER"/>\n'
                  '                <category android:name="android.intent.category.LEANBACK_LAUNCHER"/>', 1)
open(man, "w", encoding="utf-8").write(s)
dr = os.path.join(ROOT, "android/app/src/main/res/drawable")
os.makedirs(dr, exist_ok=True)
shutil.copy(os.path.join(ROOT, "assets/tv_banner.png"), os.path.join(dr, "tv_banner.png"))

# ---------------- Android : petit module natif « iptv/system » (TV, mémoire, raison de la dernière fermeture)
import glob as _glob
for ma in _glob.glob(os.path.join(ROOT, "android/app/src/main/kotlin/**/MainActivity.kt"), recursive=True):
    pkg = re.search(r"^package\s+([\w.]+)", open(ma, encoding="utf-8").read(), re.M).group(1)
    open(ma, "w", encoding="utf-8").write(f"""package {pkg}

import android.app.ActivityManager
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {{
    // TV : moteur graphique Skia. Avec Impeller, des puces de TV dessinent mal l'interface posée sur la vidéo native
    // (menus du lecteur à l'envers). Téléphones et tablettes gardent Impeller.
    override fun getFlutterEngineFlags(): List<String> {{
        val flags = super.getFlutterEngineFlags()
        return if (isTv()) flags + "--enable-impeller=false" else flags
    }}

    private fun isTv(): Boolean {{
        val ui = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        return ui.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }}

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        // lecteur vidéo natif ExoPlayer (voir ExoView.kt)
        flutterEngine.platformViewsController.registry.registerViewFactory("asvind/exo", ExoFactory(flutterEngine.dartExecutor.binaryMessenger))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "iptv/system").setMethodCallHandler {{ call, result ->
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            when (call.method) {{
                "isTv" -> result.success(isTv())
                "memory" -> {{
                    val mi = ActivityManager.MemoryInfo()
                    am.getMemoryInfo(mi)
                    result.success(mapOf("total" to mi.totalMem, "avail" to mi.availMem, "low" to mi.lowMemory,
                        "memoryClass" to am.memoryClass, "largeMemoryClass" to am.largeMemoryClass,
                        "lowRam" to am.isLowRamDevice))
                }}
                "lastExits" -> {{
                    if (Build.VERSION.SDK_INT >= 30) {{
                        result.success(am.getHistoricalProcessExitReasons(packageName, 0, 5).map {{
                            mapOf("reason" to it.reason, "description" to (it.description ?: ""), "time" to it.timestamp,
                                "pss" to it.pss, "rss" to it.rss, "importance" to it.importance)
                        }})
                    }} else {{
                        result.success(emptyList<Any>())
                    }}
                }}
                "installApk" -> {{
                    // mise à jour téléchargée depuis GitHub : le programme d'installation d'Android prend le relais
                    try {{
                        val f = java.io.File(call.argument<String>("path")!!)
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", f)
                        val i = android.content.Intent(android.content.Intent.ACTION_VIEW)
                        i.setDataAndType(uri, "application/vnd.android.package-archive")
                        i.addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        result.success(true)
                    }} catch (e: Exception) {{
                        result.error("install", e.message, null)
                    }}
                }}
                else -> result.notImplemented()
            }}
        }}
    }}
}}
""")
    # lecteur ExoPlayer natif, dans le même paquet que MainActivity
    exo = open(os.path.join(ROOT, "tool/android/ExoView.kt"), encoding="utf-8").read().replace("__PKG__", pkg)
    open(os.path.join(os.path.dirname(ma), "ExoView.kt"), "w", encoding="utf-8").write(exo)
s2 = open(man, encoding="utf-8").read()
if "largeHeap" not in s2:
    s2 = s2.replace("<application", '<application\n        android:largeHeap="true"', 1)
    open(man, "w", encoding="utf-8").write(s2)

# ---------------- Android : mise à jour depuis GitHub (APK téléchargé puis ouvert par l'installateur d'Android).
# Pas dans la version Google Play (STORE_BUILD=1) : le Play Store gère lui-même les mises à jour.
if os.environ.get("STORE_BUILD") != "1":
    s3 = open(man, encoding="utf-8").read()
    if "REQUEST_INSTALL_PACKAGES" not in s3:
        s3 = s3.replace("<application", '<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application', 1)
    if "FileProvider" not in s3:
        s3 = s3.replace("</application>", """    <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.updates"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data android:name="android.support.FILE_PROVIDER_PATHS" android:resource="@xml/update_paths"/>
        </provider>
    </application>""", 1)
    open(man, "w", encoding="utf-8").write(s3)
    xd = os.path.join(ROOT, "android/app/src/main/res/xml")
    os.makedirs(xd, exist_ok=True)
    open(os.path.join(xd, "update_paths.xml"), "w", encoding="utf-8").write(
        '<?xml version="1.0" encoding="utf-8"?>\n<paths>\n    <cache-path name="updates" path="updates/"/>\n</paths>\n')

# ---------------- Android : modules (ex. file_picker) compilés avec le même SDK récent que l'application
fix = os.path.join(ROOT, "android/fix_sdk.gradle")
open(fix, "w", encoding="utf-8").write("""subprojects { p ->
    def fix = {
        if (p.name != 'app' && p.hasProperty('android')) {
            try { p.android.compileSdkVersion 36 } catch (ignored) { }
        }
    }
    if (p.state.executed) { fix() } else { p.afterEvaluate { fix() } }
    // vérification « lint » facultative : elle plante sur les nouveaux serveurs de compilation
    p.tasks.matching { it.name.startsWith('lintVital') }.configureEach { enabled = false }
}
""")
for rname in ("android/build.gradle.kts", "android/build.gradle"):
    rp = os.path.join(ROOT, rname)
    if os.path.exists(rp):
        r = open(rp, encoding="utf-8").read()
        if "fix_sdk.gradle" not in r:
            line = 'apply(from = "fix_sdk.gradle")\n' if rname.endswith(".kts") else "apply from: 'fix_sdk.gradle'\n"
            open(rp, "w", encoding="utf-8").write(r + "\n" + line)
        break

# ---------------- Android : signature « stores » (android/key.properties créé en CI à partir des secrets)
for gname in ("android/app/build.gradle.kts", "android/app/build.gradle"):
    gp = os.path.join(ROOT, gname)
    if not os.path.exists(gp):
        continue
    g = open(gp, encoding="utf-8").read()
    if "key.properties" in g:
        break
    if gname.endswith(".kts"):
        g = "import java.util.Properties\nimport java.io.FileInputStream\n\n" + g
        g = g.replace("android {", """val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }""", 1)
        g = re.sub(r'signingConfig = signingConfigs\.getByName\("debug"\)',
                   'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") '
                   'else signingConfigs.getByName("debug")', g, count=1)
    else:
        g = g.replace("android {", """def keystoreProperties = new Properties()
def keystorePropertiesFile = rootProject.file('key.properties')
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))
}

android {
    signingConfigs {
        release {
            if (keystorePropertiesFile.exists()) {
                keyAlias keystoreProperties['keyAlias']
                keyPassword keystoreProperties['keyPassword']
                storeFile file(keystoreProperties['storeFile'])
                storePassword keystoreProperties['storePassword']
            }
        }
    }""", 1)
        g = re.sub(r"signingConfig signingConfigs\.debug",
                   "signingConfig keystorePropertiesFile.exists() ? signingConfigs.release : signingConfigs.debug", g, count=1)
    open(gp, "w", encoding="utf-8").write(g)
    break

# ---------------- iOS
plist = os.path.join(ROOT, "ios/Runner/Info.plist")
p = open(plist, encoding="utf-8").read()
p = re.sub(r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", rf"\g<1>{APP}\g<2>", p)
if "NSAppTransportSecurity" not in p:
    extra = ("\t<key>NSAppTransportSecurity</key>\n\t<dict>\n\t\t<key>NSAllowsArbitraryLoads</key>\n\t\t<true/>\n"
             "\t\t<key>NSAllowsArbitraryLoadsForMedia</key>\n\t\t<true/>\n\t</dict>\n"
             "\t<key>UIFileSharingEnabled</key>\n\t<true/>\n"
             "\t<key>LSSupportsOpeningDocumentsInPlace</key>\n\t<true/>\n"
             "\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>\n"
             "\t<key>NSLocalNetworkUsageDescription</key>\n"
             "\t<string>Recevoir une liste M3U envoyée depuis un autre appareil du même réseau Wi-Fi.</string>\n")
    idx = p.rfind("</dict>")
    p = p[:idx] + extra + p[idx:]
open(plist, "w", encoding="utf-8").write(p)
pod = os.path.join(ROOT, "ios/Podfile")
if os.path.exists(pod):
    t = open(pod, encoding="utf-8").read()
    t = re.sub(r"^#?\s*platform :ios, '[\d.]+'", "platform :ios, '13.0'", t, flags=re.M)
    open(pod, "w", encoding="utf-8").write(t)
pbx = os.path.join(ROOT, "ios/Runner.xcodeproj/project.pbxproj")
t = open(pbx, encoding="utf-8").read()
t = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;", "IPHONEOS_DEPLOYMENT_TARGET = 13.0;", t)
open(pbx, "w", encoding="utf-8").write(t)
print("Plateformes configurées.")

# ---------------- Android : bibliothèques ExoPlayer (Media3) pour le lecteur natif
MEDIA3 = "1.9.1"
for gname in ("android/app/build.gradle.kts", "android/app/build.gradle"):
    gp = os.path.join(ROOT, gname)
    if not os.path.exists(gp):
        continue
    g = open(gp, encoding="utf-8").read()
    if "androidx.media3" not in g:
        mods = ["exoplayer", "exoplayer-hls", "exoplayer-dash", "ui"]
        if gname.endswith(".kts"):
            deps = "\n".join(f'    implementation("androidx.media3:media3-{m}:{MEDIA3}")' for m in mods)
        else:
            deps = "\n".join(f"    implementation 'androidx.media3:media3-{m}:{MEDIA3}'" for m in mods)
        g += "\ndependencies {\n" + deps + "\n}\n"
        open(gp, "w", encoding="utf-8").write(g)
    break

# ---------------- Windows (version de bureau Flutter) : nom de l'application et de la fenêtre
wcm = os.path.join(ROOT, "windows/CMakeLists.txt")
if os.path.exists(wcm):
    t = open(wcm, encoding="utf-8").read()
    t = t.replace('set(BINARY_NAME "iptv_player")', 'set(BINARY_NAME "IPTV-Player")')
    open(wcm, "w", encoding="utf-8").write(t)
    mc = os.path.join(ROOT, "windows/runner/main.cpp")
    if os.path.exists(mc):
        t = open(mc, encoding="utf-8").read()
        t = t.replace('L"iptv_player"', 'L"IPTV Player"').replace("Win32Window::Size size(1280, 720);", "Win32Window::Size size(1600, 900);")
        open(mc, "w", encoding="utf-8").write(t)
    rc = os.path.join(ROOT, "windows/runner/Runner.rc")
    if os.path.exists(rc):
        t = open(rc, encoding="utf-8").read()
        t = t.replace('"iptv_player"', '"IPTV Player"').replace('"iptv_player.exe"', '"IPTV-Player.exe"')
        open(rc, "w", encoding="utf-8").write(t)

# ---------------- Mac (version de bureau Flutter) : nom, accès réseau (listes, Jellyfin, envoi par QR) et fichiers
mac = os.path.join(ROOT, "macos/Runner")
if os.path.isdir(mac):
    ai = os.path.join(mac, "Configs/AppInfo.xcconfig")
    if os.path.exists(ai):
        t = open(ai, encoding="utf-8").read()
        t = re.sub(r"PRODUCT_NAME = .*", "PRODUCT_NAME = IPTV Player", t)
        open(ai, "w", encoding="utf-8").write(t)
    keys = ["com.apple.security.network.client", "com.apple.security.network.server",
            "com.apple.security.files.user-selected.read-write", "com.apple.security.files.downloads.read-write"]
    for ent in ("DebugProfile.entitlements", "Release.entitlements"):
        ep = os.path.join(mac, ent)
        if not os.path.exists(ep):
            continue
        t = open(ep, encoding="utf-8").read()
        add = "".join(f"\t<key>{k}</key>\n\t<true/>\n" for k in keys if k not in t)
        t = t.replace("</dict>", add + "</dict>", 1)
        open(ep, "w", encoding="utf-8").write(t)
