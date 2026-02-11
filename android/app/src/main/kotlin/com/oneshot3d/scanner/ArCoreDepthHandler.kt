package com.oneshot3d.scanner

import android.app.Activity
import android.graphics.SurfaceTexture
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import com.google.ar.core.*
import com.google.ar.core.exceptions.*
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGL10
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.egl.EGLContext
import javax.microedition.khronos.egl.EGLDisplay
import javax.microedition.khronos.egl.EGLSurface

/**
 * Production-ready ARCore Depth API handler for Flutter
 * Manages ARCore session and provides depth data capture
 * Streams camera preview to Flutter via TextureRegistry
 */
class ArCoreDepthHandler(
    private val activity: Activity,
    private val textureRegistry: TextureRegistry
) : MethodChannel.MethodCallHandler {
    
    companion object {
        private const val TAG = "ArCoreDepthHandler"
        private const val CHANNEL_NAME = "com.oneshot3d/arcore_depth"
        
        // Vertex shader - simple passthrough for fullscreen quad
        private const val VERTEX_SHADER = """
            attribute vec4 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() {
                gl_Position = a_Position;
                v_TexCoord = a_TexCoord;
            }
        """
        
        // Fragment shader for external OES texture (ARCore camera)
        private const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 v_TexCoord;
            uniform samplerExternalOES u_Texture;
            void main() {
                gl_FragColor = texture2D(u_Texture, v_TexCoord);
            }
        """
        
        // Fullscreen quad vertices (normalized device coordinates)
        private val QUAD_VERTICES = floatArrayOf(
            -1.0f, -1.0f,  // Bottom-left
             1.0f, -1.0f,  // Bottom-right
            -1.0f,  1.0f,  // Top-left
             1.0f,  1.0f   // Top-right
        )
        
        // Texture coordinates (flipped vertically for Android)
        private val QUAD_TEX_COORDS = floatArrayOf(
            0.0f, 1.0f,  // Bottom-left
            1.0f, 1.0f,  // Bottom-right
            0.0f, 0.0f,  // Top-left
            1.0f, 0.0f   // Top-right
        )
    }

    private var session: Session? = null
    private var isSessionRunning = false
    private var arCoreTextureId: Int = -1
    
    // Flutter texture for camera preview
    private var flutterTextureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var flutterSurfaceTexture: SurfaceTexture? = null
    private var previewSurface: Surface? = null
    
    // EGL context for GL operations
    private var egl: EGL10? = null
    private var eglDisplay: EGLDisplay? = null
    private var eglContext: EGLContext? = null
    private var eglSurface: EGLSurface? = null
    
    // For rendering camera to preview
    private var frameUpdateHandler: Handler? = null
    private var isPreviewActive = false
    
    // Shader program for texture rendering
    private var shaderProgram: Int = 0
    private var positionHandle: Int = 0
    private var texCoordHandle: Int = 0
    private var textureHandle: Int = 0
    
    // Vertex buffers for fullscreen quad
    private var vertexBuffer: FloatBuffer? = null
    private var texCoordBuffer: FloatBuffer? = null
    
    // EGL surface for rendering to Flutter texture
    private var flutterEglSurface: EGLSurface? = null
    private var previewWidth: Int = 0
    private var previewHeight: Int = 0
    private var shaderInitialized: Boolean = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkDepthAvailability" -> checkDepthAvailability(result)
            "initialize" -> initialize(result)
            "startSession" -> startSession(result)
            "stopSession" -> stopSession(result)
            "captureDepthFrame" -> captureDepthFrame(result)
            "getCameraIntrinsics" -> getCameraIntrinsics(result)
            "getTrackingStatus" -> getTrackingStatus(result)
            "getPreviewTextureId" -> getPreviewTextureId(result)
            else -> result.notImplemented()
        }
    }
    
    /**
     * Get the Flutter texture ID for camera preview
     */
    private fun getPreviewTextureId(result: MethodChannel.Result) {
        val textureId = flutterTextureEntry?.id() ?: -1L
        Log.i(TAG, "Returning preview texture ID: $textureId")
        result.success(textureId)
    }

    /**
     * Check if ARCore and Depth API are supported on this device
     */
    private fun checkDepthAvailability(result: MethodChannel.Result) {
        try {
            // Check if ARCore is supported
            val availability = ArCoreApk.getInstance().checkAvailability(activity)
            if (availability != ArCoreApk.Availability.SUPPORTED_INSTALLED) {
                Log.w(TAG, "ARCore not installed or not supported. Availability: $availability")
                result.success(false)
                return
            }

            // Check if depth is supported
            val tempSession = Session(activity)
            val config = Config(tempSession)
            
            val depthSupported = tempSession.isDepthModeSupported(Config.DepthMode.AUTOMATIC)
            
            tempSession.close()
            
            if (!depthSupported) {
                Log.w(TAG, "Device does not support ARCore Depth API")
            } else {
                Log.i(TAG, "ARCore Depth API is supported on this device")
            }
            
            result.success(depthSupported)
        } catch (e: UnavailableDeviceNotCompatibleException) {
            Log.e(TAG, "Device not compatible with ARCore", e)
            result.success(false)
        } catch (e: Exception) {
            Log.e(TAG, "Error checking depth availability", e)
            result.error("CHECK_FAILED", e.message, null)
        }
    }

    /**
     * Initialize ARCore session with depth enabled and Flutter texture for preview
     */
    private fun initialize(result: MethodChannel.Result) {
        try {
            if (session != null) {
                Log.i(TAG, "Session already initialized")
                result.success(true)
                return
            }

            // Initialize EGL context for GL operations
            if (!initializeEGL()) {
                result.error("GL_INIT_FAILED", "Failed to initialize OpenGL context", null)
                return
            }
            
            // Create Flutter texture entry for camera preview
            activity.runOnUiThread {
                try {
                    flutterTextureEntry = textureRegistry.createSurfaceTexture()
                    flutterSurfaceTexture = flutterTextureEntry?.surfaceTexture()
                    
                    // Set texture size (will be updated when we get camera dimensions)
                    flutterSurfaceTexture?.setDefaultBufferSize(1080, 1920)
                    flutterSurfaceTexture?.setOnFrameAvailableListener { surfaceTexture ->
                        // Frame available - Flutter will automatically update
                    }
                    
                    Log.i(TAG, "Flutter texture created with ID: ${flutterTextureEntry?.id()}")
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to create Flutter texture", e)
                }
            }

            // Create ARCore session
            session = Session(activity).apply {
                // Configure session for depth
                val config = Config(this).apply {
                    // Enable depth
                    depthMode = Config.DepthMode.AUTOMATIC
                    
                    // Optimize for quick startup
                    focusMode = Config.FocusMode.AUTO
                    updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                    
                    // Enable plane detection to help with tracking
                    planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
                }
                configure(config)
            }

            Log.i(TAG, "ARCore session initialized successfully with Depth API")
            result.success(true)
            
        } catch (e: UnavailableArcoreNotInstalledException) {
            Log.e(TAG, "ARCore not installed", e)
            result.error("ARCORE_NOT_INSTALLED", 
                "Please install ARCore from Google Play Store", null)
        } catch (e: UnavailableDeviceNotCompatibleException) {
            Log.e(TAG, "Device not compatible", e)
            result.error("DEVICE_NOT_COMPATIBLE", 
                "This device doesn't support ARCore", null)
        } catch (e: UnavailableApkTooOldException) {
            Log.e(TAG, "ARCore APK too old", e)
            result.error("ARCORE_OUTDATED", 
                "Please update ARCore from Google Play Store", null)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to initialize ARCore", e)
            result.error("INIT_FAILED", e.message, null)
        }
    }
    
    /**
     * Initialize headless EGL context for OpenGL operations
     */
    private fun initializeEGL(): Boolean {
        try {
            egl = EGLContext.getEGL() as EGL10
            eglDisplay = egl!!.eglGetDisplay(EGL10.EGL_DEFAULT_DISPLAY)
            
            val version = IntArray(2)
            egl!!.eglInitialize(eglDisplay, version)
            
            val configAttribs = intArrayOf(
                EGL10.EGL_RENDERABLE_TYPE, 4, // EGL_OPENGL_ES2_BIT
                EGL10.EGL_RED_SIZE, 8,
                EGL10.EGL_GREEN_SIZE, 8,
                EGL10.EGL_BLUE_SIZE, 8,
                EGL10.EGL_ALPHA_SIZE, 8,
                EGL10.EGL_DEPTH_SIZE, 0,
                EGL10.EGL_STENCIL_SIZE, 0,
                EGL10.EGL_NONE
            )
            
            val configs = arrayOfNulls<EGLConfig>(1)
            val numConfigs = IntArray(1)
            egl!!.eglChooseConfig(eglDisplay, configAttribs, configs, 1, numConfigs)
            
            val contextAttribs = intArrayOf(
                0x3098, 2, // EGL_CONTEXT_CLIENT_VERSION
                EGL10.EGL_NONE
            )
            
            eglContext = egl!!.eglCreateContext(
                eglDisplay,
                configs[0],
                EGL10.EGL_NO_CONTEXT,
                contextAttribs
            )
            
            val surfaceAttribs = intArrayOf(
                EGL10.EGL_WIDTH, 1,
                EGL10.EGL_HEIGHT, 1,
                EGL10.EGL_NONE
            )
            
            eglSurface = egl!!.eglCreatePbufferSurface(
                eglDisplay,
                configs[0],
                surfaceAttribs
            )
            
            egl!!.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
            
            Log.i(TAG, "EGL context initialized successfully")
            return true
            
        } catch (e: Exception) {
            Log.e(TAG, "Failed to initialize EGL", e)
            return false
        }
    }
    
    /**
     * Create an OpenGL external texture for ARCore camera feed
     * ARCore requires GL_TEXTURE_EXTERNAL_OES for camera frames
     */
    private fun createARCoreTexture(): Int {
        val textures = IntArray(1)
        GLES20.glGenTextures(1, textures, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textures[0])
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MIN_FILTER,
            GLES20.GL_LINEAR
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MAG_FILTER,
            GLES20.GL_LINEAR
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_S,
            GLES20.GL_CLAMP_TO_EDGE
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_T,
            GLES20.GL_CLAMP_TO_EDGE
        )
        return textures[0]
    }

    /**
     * Start the ARCore session with camera preview streaming to Flutter
     */
    private fun startSession(result: MethodChannel.Result) {
        try {
            val currentSession = session
            if (currentSession == null) {
                result.error("NOT_INITIALIZED", "Session not initialized", null)
                return
            }

            if (isSessionRunning) {
                Log.i(TAG, "Session already running")
                result.success(true)
                return
            }

            // Make EGL context current
            egl?.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
            
            // Create texture for ARCore camera feed if not already created
            if (arCoreTextureId == -1) {
                arCoreTextureId = createARCoreTexture()
                Log.i(TAG, "Created ARCore camera texture ID: $arCoreTextureId")
            }
            
            // Set the texture name for ARCore to render to
            currentSession.setCameraTextureName(arCoreTextureId)
            
            // Set display geometry for ARCore tracking
            val displayWidth = 1080
            val displayHeight = 2400
            currentSession.setDisplayGeometry(
                0, // rotation
                displayWidth,
                displayHeight
            )
            Log.i(TAG, "Set display geometry: ${displayWidth}x${displayHeight}")

            currentSession.resume()
            isSessionRunning = true
            isPreviewActive = true
            
            // Start frame update loop for preview streaming
            startPreviewLoop()
            
            Log.i(TAG, "ARCore session started with camera preview")
            result.success(true)
            
        } catch (e: CameraNotAvailableException) {
            Log.e(TAG, "Camera not available", e)
            result.error("CAMERA_NOT_AVAILABLE", 
                "Camera is being used by another application", null)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start session", e)
            result.error("START_FAILED", e.message, null)
        }
    }
    
    /**
     * Start the preview update loop to stream camera frames to Flutter
     */
    private fun startPreviewLoop() {
        if (frameUpdateHandler == null) {
            frameUpdateHandler = Handler(Looper.getMainLooper())
        }
        
        val frameRunnable = object : Runnable {
            override fun run() {
                if (!isPreviewActive || !isSessionRunning) {
                    return
                }
                
                try {
                    // Make EGL context current on this thread
                    egl?.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
                    
                    // Update ARCore frame - this feeds the camera to ARCore
                    val frame = session?.update()
                    
                    // Get camera image and update Flutter texture
                    updateFlutterPreview(frame)
                    
                } catch (e: Exception) {
                    // Silent fail for preview - don't interrupt tracking
                }
                
                // Schedule next frame (~30fps)
                frameUpdateHandler?.postDelayed(this, 33)
            }
        }
        
        frameUpdateHandler?.post(frameRunnable)
    }
    
    /**
     * Update Flutter texture with camera preview using OpenGL rendering
     * Renders ARCore's camera texture to Flutter's SurfaceTexture
     */
    private fun updateFlutterPreview(frame: Frame?) {
        if (frame == null || flutterSurfaceTexture == null || egl == null) return
        
        try {
            // Get camera image dimensions and update if changed
            try {
                val cameraImage = frame.acquireCameraImage()
                cameraImage?.let {
                    val width = it.width
                    val height = it.height
                    if (width != previewWidth || height != previewHeight) {
                        previewWidth = width
                        previewHeight = height
                        flutterSurfaceTexture?.setDefaultBufferSize(width, height)
                        createFlutterEglSurface()
                        Log.i(TAG, "Updated preview size: ${width}x${height}")
                    }
                    it.close()
                }
            } catch (e: NotYetAvailableException) {
                // Normal during startup
            }
            
            // Initialize shader if not done
            if (!shaderInitialized) {
                initializeShader()
            }
            
            // Ensure we have a valid EGL surface for Flutter texture
            if (flutterEglSurface == null || flutterEglSurface == EGL10.EGL_NO_SURFACE) {
                createFlutterEglSurface()
            }
            
            if (flutterEglSurface == null || !shaderInitialized) return
            
            // Make Flutter surface current for rendering
            if (!egl!!.eglMakeCurrent(eglDisplay, flutterEglSurface, flutterEglSurface, eglContext)) {
                Log.w(TAG, "Failed to make Flutter EGL surface current")
                return
            }
            
            // Set viewport
            val width = if (previewWidth > 0) previewWidth else 1080
            val height = if (previewHeight > 0) previewHeight else 1920
            GLES20.glViewport(0, 0, width, height)
            
            // Clear and render
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            
            // Use shader program
            GLES20.glUseProgram(shaderProgram)
            
            // Bind ARCore camera texture
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, arCoreTextureId)
            GLES20.glUniform1i(textureHandle, 0)
            
            // Set vertex positions
            vertexBuffer?.position(0)
            GLES20.glVertexAttribPointer(positionHandle, 2, GLES20.GL_FLOAT, false, 0, vertexBuffer)
            GLES20.glEnableVertexAttribArray(positionHandle)
            
            // Set texture coordinates
            texCoordBuffer?.position(0)
            GLES20.glVertexAttribPointer(texCoordHandle, 2, GLES20.GL_FLOAT, false, 0, texCoordBuffer)
            GLES20.glEnableVertexAttribArray(texCoordHandle)
            
            // Draw fullscreen quad
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            
            // Disable vertex arrays
            GLES20.glDisableVertexAttribArray(positionHandle)
            GLES20.glDisableVertexAttribArray(texCoordHandle)
            
            // Swap buffers to Flutter texture
            egl!!.eglSwapBuffers(eglDisplay, flutterEglSurface)
            
        } catch (e: Exception) {
            Log.w(TAG, "Preview update failed: ${e.message}")
        }
    }
    
    /**
     * Create EGL surface for rendering to Flutter's SurfaceTexture
     */
    private fun createFlutterEglSurface() {
        try {
            // Destroy old surface if exists
            flutterEglSurface?.let {
                if (it != EGL10.EGL_NO_SURFACE) {
                    egl?.eglDestroySurface(eglDisplay, it)
                }
            }
            
            val surfaceTexture = flutterSurfaceTexture ?: return
            
            // Create window surface from Flutter's SurfaceTexture
            flutterEglSurface = egl?.eglCreateWindowSurface(
                eglDisplay,
                getEglConfig(),
                surfaceTexture,
                intArrayOf(EGL10.EGL_NONE)
            )
            
            if (flutterEglSurface == EGL10.EGL_NO_SURFACE) {
                Log.e(TAG, "Failed to create Flutter EGL surface")
            } else {
                Log.i(TAG, "Flutter EGL surface created successfully")
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error creating Flutter EGL surface", e)
        }
    }
    
    /**
     * Get EGL config for surface creation
     */
    private fun getEglConfig(): EGLConfig? {
        val configAttribs = intArrayOf(
            EGL10.EGL_RENDERABLE_TYPE, 4, // EGL_OPENGL_ES2_BIT
            EGL10.EGL_RED_SIZE, 8,
            EGL10.EGL_GREEN_SIZE, 8,
            EGL10.EGL_BLUE_SIZE, 8,
            EGL10.EGL_ALPHA_SIZE, 8,
            EGL10.EGL_NONE
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val numConfigs = IntArray(1)
        egl?.eglChooseConfig(eglDisplay, configAttribs, configs, 1, numConfigs)
        return configs[0]
    }
    
    /**
     * Initialize shader program for camera texture rendering
     */
    private fun initializeShader() {
        try {
            // Make EGL context current
            egl?.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
            
            // Compile vertex shader
            val vertexShader = compileShader(GLES20.GL_VERTEX_SHADER, VERTEX_SHADER)
            if (vertexShader == 0) {
                Log.e(TAG, "Failed to compile vertex shader")
                return
            }
            
            // Compile fragment shader
            val fragmentShader = compileShader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
            if (fragmentShader == 0) {
                GLES20.glDeleteShader(vertexShader)
                Log.e(TAG, "Failed to compile fragment shader")
                return
            }
            
            // Create and link program
            shaderProgram = GLES20.glCreateProgram()
            GLES20.glAttachShader(shaderProgram, vertexShader)
            GLES20.glAttachShader(shaderProgram, fragmentShader)
            GLES20.glLinkProgram(shaderProgram)
            
            // Check link status
            val linkStatus = IntArray(1)
            GLES20.glGetProgramiv(shaderProgram, GLES20.GL_LINK_STATUS, linkStatus, 0)
            if (linkStatus[0] == 0) {
                val error = GLES20.glGetProgramInfoLog(shaderProgram)
                Log.e(TAG, "Shader program link failed: $error")
                GLES20.glDeleteProgram(shaderProgram)
                shaderProgram = 0
                return
            }
            
            // Get attribute and uniform locations
            positionHandle = GLES20.glGetAttribLocation(shaderProgram, "a_Position")
            texCoordHandle = GLES20.glGetAttribLocation(shaderProgram, "a_TexCoord")
            textureHandle = GLES20.glGetUniformLocation(shaderProgram, "u_Texture")
            
            // Create vertex buffers
            vertexBuffer = ByteBuffer.allocateDirect(QUAD_VERTICES.size * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
                .put(QUAD_VERTICES)
            vertexBuffer?.position(0)
            
            texCoordBuffer = ByteBuffer.allocateDirect(QUAD_TEX_COORDS.size * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
                .put(QUAD_TEX_COORDS)
            texCoordBuffer?.position(0)
            
            // Cleanup shaders (no longer needed after linking)
            GLES20.glDeleteShader(vertexShader)
            GLES20.glDeleteShader(fragmentShader)
            
            shaderInitialized = true
            Log.i(TAG, "Shader program initialized successfully")
            
        } catch (e: Exception) {
            Log.e(TAG, "Failed to initialize shader", e)
        }
    }
    
    /**
     * Compile a GLSL shader
     */
    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, source)
        GLES20.glCompileShader(shader)
        
        val compileStatus = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compileStatus, 0)
        if (compileStatus[0] == 0) {
            val error = GLES20.glGetShaderInfoLog(shader)
            Log.e(TAG, "Shader compile error: $error")
            GLES20.glDeleteShader(shader)
            return 0
        }
        return shader
    }

    /**
     * Stop the ARCore session
     */
    private fun stopSession(result: MethodChannel.Result) {
        try {
            isPreviewActive = false
            session?.pause()
            isSessionRunning = false
            Log.i(TAG, "ARCore session stopped")
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "Error stopping session", e)
            result.error("STOP_FAILED", e.message, null)
        }
    }

    /**
     * Capture current frame with depth data
     */
    private fun captureDepthFrame(result: MethodChannel.Result) {
        try {
            val currentSession = session
            if (currentSession == null || !isSessionRunning) {
                result.error("NOT_RUNNING", "Session not running", null)
                return
            }

            // Make sure EGL context is current
            egl?.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)

            // Get current frame
            val frame = currentSession.update()
            
            // Check tracking state
            if (frame.camera.trackingState != TrackingState.TRACKING) {
                Log.w(TAG, "Camera not tracking. State: ${frame.camera.trackingState}")
                result.error("NOT_TRACKING", 
                    "Move device slowly to help ARCore track the environment", null)
                return
            }

            // Try to acquire depth image
            val depthImage = frame.acquireDepthImage16Bits()
            
            if (depthImage == null) {
                Log.w(TAG, "Depth image not available yet")
                result.error("DEPTH_NOT_AVAILABLE", 
                    "Depth data not ready. Keep moving device to build depth map", null)
                return
            }

            try {
                // Extract depth data
                val width = depthImage.width
                val height = depthImage.height
                val buffer = depthImage.planes[0].buffer
                
                // Convert to byte array (16-bit depth values in millimeters)
                val depthBytes = ByteArray(buffer.remaining())
                buffer.rewind()
                buffer.get(depthBytes)
                
                Log.i(TAG, "Captured depth frame: ${width}x${height}, " +
                        "${depthBytes.size} bytes")
                
                // Return depth data
                val resultMap = hashMapOf<String, Any>(
                    "depthData" to depthBytes,
                    "width" to width,
                    "height" to height,
                    "format" to "DEPTH16",
                    "timestamp" to System.currentTimeMillis()
                )
                
                result.success(resultMap)
                
            } finally {
                depthImage.close()
            }
            
        } catch (e: NotYetAvailableException) {
            Log.w(TAG, "Depth not yet available", e)
            result.error("DEPTH_NOT_READY", 
                "Keep moving device to build depth map", null)
        } catch (e: Exception) {
            Log.e(TAG, "Error capturing depth frame", e)
            result.error("CAPTURE_FAILED", e.message, null)
        }
    }

    /**
     * Get camera intrinsics from ARCore
     */
    private fun getCameraIntrinsics(result: MethodChannel.Result) {
        try {
            val currentSession = session
            if (currentSession == null) {
                result.error("NOT_INITIALIZED", "Session not initialized", null)
                return
            }

            // Get latest frame to access camera intrinsics
            val frame = currentSession.update()
            val camera = frame.camera
            
            // Get camera intrinsics
            val intrinsics = camera.textureIntrinsics
            val focalLength = intrinsics.focalLength // [fx, fy]
            val principalPoint = intrinsics.principalPoint // [cx, cy]
            val imageDimensions = intrinsics.imageDimensions // [width, height]
            
            val resultMap = hashMapOf<String, Any>(
                "fx" to focalLength[0],
                "fy" to focalLength[1],
                "cx" to principalPoint[0],
                "cy" to principalPoint[1],
                "width" to imageDimensions[0],
                "height" to imageDimensions[1]
            )
            
            Log.i(TAG, "Camera intrinsics: fx=${focalLength[0]}, fy=${focalLength[1]}, " +
                    "cx=${principalPoint[0]}, cy=${principalPoint[1]}")
            
            result.success(resultMap)
            
        } catch (e: Exception) {
            Log.e(TAG, "Error getting camera intrinsics", e)
            result.error("INTRINSICS_FAILED", e.message, null)
        }
    }

    /**
     * Get current tracking status - helps debug why capture fails
     * Returns detailed tracking information without attempting capture
     */
    private fun getTrackingStatus(result: MethodChannel.Result) {
        try {
            val currentSession = session
            if (currentSession == null || !isSessionRunning) {
                result.success(hashMapOf(
                    "ready" to false,
                    "reason" to "Session not running",
                    "trackingState" to "NOT_STARTED"
                ))
                return
            }

            // Make sure EGL context is current
            egl?.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)

            // Get current frame
            val frame = currentSession.update()
            val trackingState = frame.camera.trackingState
            
            // Check if depth is available
            var depthAvailable = false
            try {
                val depthImage = frame.acquireDepthImage16Bits()
                depthAvailable = depthImage != null
                depthImage?.close()
            } catch (e: NotYetAvailableException) {
                depthAvailable = false
            }

            val ready = trackingState == TrackingState.TRACKING && depthAvailable
            
            var reason = when {
                trackingState != TrackingState.TRACKING -> 
                    "Not tracking - move device slowly left-right to help ARCore track"
                !depthAvailable -> 
                    "Depth not ready - continue moving device to build depth map"
                else -> 
                    "Ready to capture"
            }
            
            val statusMap = hashMapOf<String, Any>(
                "ready" to ready,
                "reason" to reason,
                "trackingState" to trackingState.toString(),
                "depthAvailable" to depthAvailable
            )
            
            Log.i(TAG, "Tracking status: $trackingState, depth: $depthAvailable, ready: $ready")
            result.success(statusMap)
            
        } catch (e: Exception) {
            Log.e(TAG, "Error getting tracking status", e)
            result.error("STATUS_CHECK_FAILED", e.message, null)
        }
    }

    /**
     * Clean up resources
     */
    fun dispose() {
        try {
            // Stop preview loop
            isPreviewActive = false
            frameUpdateHandler?.removeCallbacksAndMessages(null)
            frameUpdateHandler = null
            
            // Stop ARCore session
            session?.close()
            session = null
            isSessionRunning = false
            
            // Clean up Flutter texture
            previewSurface?.release()
            previewSurface = null
            flutterSurfaceTexture = null
            flutterTextureEntry?.release()
            flutterTextureEntry = null
            
            // Clean up ARCore GL texture
            if (arCoreTextureId != -1) {
                val textures = intArrayOf(arCoreTextureId)
                GLES20.glDeleteTextures(1, textures, 0)
                arCoreTextureId = -1
            }
            
            // Clean up EGL
            egl?.let {
                it.eglMakeCurrent(
                    eglDisplay,
                    EGL10.EGL_NO_SURFACE,
                    EGL10.EGL_NO_SURFACE,
                    EGL10.EGL_NO_CONTEXT
                )
                if (eglSurface != null) {
                    it.eglDestroySurface(eglDisplay, eglSurface)
                }
                if (eglContext != null) {
                    it.eglDestroyContext(eglDisplay, eglContext)
                }
                it.eglTerminate(eglDisplay)
            }
            
            egl = null
            eglDisplay = null
            eglContext = null
            eglSurface = null
            
            Log.i(TAG, "ArCoreDepthHandler disposed")
        } catch (e: Exception) {
            Log.e(TAG, "Error disposing handler", e)
        }
    }
}
