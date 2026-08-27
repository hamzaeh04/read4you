package com.example.ebook_learning

import android.Manifest
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val methodChannelName = "ebook_learning/azure_pronunciation"
    private val eventChannelName = "ebook_learning/azure_pronunciation/events"
    private val recordAudioPermissionRequestCode = 5721

    private val azureHandler by lazy { AzurePronunciationHandler(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler(azureHandler)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(azureHandler)

        requestMicrophonePermissionIfNeeded()
    }

    // The Azure Speech SDK opens the mic natively — it doesn't trigger
    // Android's runtime permission dialog itself, so this app has to ask
    // for RECORD_AUDIO explicitly. Requested proactively here (app start)
    // rather than only when the mic button is tapped, so the OS dialog has
    // already been answered by the time the reader gets there in normal
    // use.
    private fun requestMicrophonePermissionIfNeeded() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                recordAudioPermissionRequestCode,
            )
        }
    }

    override fun onDestroy() {
        azureHandler.dispose()
        super.onDestroy()
    }
}
