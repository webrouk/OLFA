// Copy to android/app/src/main/kotlin/<your package>/DeviceIdentity.kt and call
// DeviceIdentity.register(flutterEngine, this) in MainActivity.configureFlutterEngine
// (see platform_assets/README.md → "Accounts per device").
//
// Returns the raw material of the device fingerprint. The app hashes it
// (SHA-256) before it leaves the phone and the server keeps only an HMAC.
// ANDROID_ID survives reinstalling the app (it changes only on a factory reset
// or for a different app-signing key), unlike the app's own install id.
package app.olfa

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

object DeviceIdentity {
    @SuppressLint("HardwareIds")
    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "olfa/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "fingerprintSource" -> {
                    val id = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID) ?: ""
                    result.success(if (id.isEmpty()) null else "android|$id|${Build.MANUFACTURER}|${Build.MODEL}")
                }
                else -> result.notImplemented()
            }
        }
    }
}
