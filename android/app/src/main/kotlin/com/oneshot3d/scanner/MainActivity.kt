package com.oneshot3d.scanner

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var depthHandler: ArCoreDepthHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // Get TextureRegistry for camera preview rendering
        val textureRegistry = flutterEngine.renderer
        
        // Register ARCore Depth method channel with texture support
        depthHandler = ArCoreDepthHandler(this, textureRegistry)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.oneshot3d/arcore_depth"
        ).setMethodCallHandler(depthHandler)
    }

    override fun onDestroy() {
        depthHandler?.dispose()
        depthHandler = null
        super.onDestroy()
    }
}