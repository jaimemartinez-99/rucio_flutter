package com.rucio.rucio_flutter

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AndroidUpdates(this).register(flutterEngine.dartExecutor.binaryMessenger)
        val downloads = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rucio/catalog_download")
        downloads.setMethodCallHandler { call, result ->
            if (call.method != "listen") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val id = (call.arguments as Number).toLong()
            val view = WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, id)
            if (view == null) {
                result.error("unavailable", "WebView unavailable", null)
                return@setMethodCallHandler
            }
            view.setDownloadListener { url, _, disposition, mime, size ->
                val name = android.webkit.URLUtil.guessFileName(url, disposition, mime)
                downloads.invokeMethod("download", mapOf("id" to id, "url" to url, "name" to name, "size" to size))
            }
            result.success(null)
        }
    }
}
