package com.example.bt_chat

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.bt_chat/model_assets",
        ).setMethodCallHandler { call, result ->
            if (call.method != "copyBundledModel") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val assetPath = call.argument<String>("assetPath")
            val fileName = call.argument<String>("fileName")
            val expectedLength = call.argument<Number>("expectedLength")?.toLong()
            if (assetPath.isNullOrBlank() ||
                fileName.isNullOrBlank() ||
                expectedLength == null ||
                expectedLength <= 0 ||
                fileName.contains('/') ||
                fileName.contains('\\') ||
                !fileName.endsWith(".gguf")
            ) {
                result.error("invalid_model_asset", "Invalid bundled model path.", null)
                return@setMethodCallHandler
            }

            Thread({
                try {
                    val modelDirectory = File(filesDir, "offline_models")
                    if (!modelDirectory.exists() && !modelDirectory.mkdirs()) {
                        throw IOException("Could not create the offline model directory.")
                    }

                    val modelFile = File(modelDirectory, fileName)
                    if (!modelFile.isFile || modelFile.length() != expectedLength) {
                        val temporaryFile = File(modelDirectory, "$fileName.tmp")
                        assets.open("flutter_assets/$assetPath").use { input ->
                            temporaryFile.outputStream().buffered().use { output ->
                                input.copyTo(output)
                            }
                        }
                        if (temporaryFile.length() != expectedLength) {
                            temporaryFile.delete()
                            throw IOException("The bundled model has an unexpected file size.")
                        }
                        if (!temporaryFile.renameTo(modelFile)) {
                            temporaryFile.delete()
                            throw IOException("Could not finish copying the bundled model.")
                        }
                    }

                    runOnUiThread {
                        result.success(modelFile.absolutePath)
                    }
                } catch (error: Exception) {
                    runOnUiThread {
                        result.error(
                            "model_copy_failed",
                            "Could not copy the bundled offline model.",
                            error.message,
                        )
                    }
                }
            }, "bitai-model-copy").start()
        }
    }
}
