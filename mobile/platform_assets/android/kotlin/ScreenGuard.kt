// Copy to android/app/src/main/kotlin/<your package>/ScreenGuard.kt and call
// ScreenGuard.register(flutterEngine, this) in MainActivity.configureFlutterEngine
// (see platform_assets/README.md → "Chats: no screenshots").
//
// "secure" true → FLAG_SECURE: screenshots and screen recordings of the window
// come out black and the recent-apps preview is blank. Used while a chat is open.
package app.olfa

import android.app.Activity
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

object ScreenGuard {
    fun register(engine: FlutterEngine, activity: Activity) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "olfa/screen_guard").setMethodCallHandler { call, result ->
            when (call.method) {
                "secure" -> {
                    val on = call.arguments as? Boolean ?: false
                    activity.runOnUiThread {
                        if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
