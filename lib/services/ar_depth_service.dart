import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';

import '../models/camera_intrinsics.dart';
import 'depth_camera_service.dart'; // Keep the CaptureResult and DepthFrame models

/// Production-ready AR depth service using ARCore Depth API
/// Uses ONLY ARCore - no Flutter Camera plugin to avoid conflicts
class ArDepthService {
  static const MethodChannel _channel = MethodChannel(
    'com.oneshot3d/arcore_depth',
  );

  static final ArDepthService _instance = ArDepthService._internal();
  factory ArDepthService() => _instance;
  ArDepthService._internal();

  bool _initialized = false;
  bool _sessionStarted = false;
  CameraIntrinsics? _cachedIntrinsics;

  /// Check if ARCore depth is available on this device
  Future<bool> checkArAvailability() async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'checkDepthAvailability',
      );
      if (result == null || !result) {
        print('❌ ARCore Depth API not available on this device');
        print('Your Samsung A52 should support it. Make sure:');
        print('1. ARCore is installed from Google Play Store');
        print('2. ARCore is up to date');
        print('3. Camera permissions are granted');
        return false;
      }
      print('✓ ARCore Depth API is supported on this device');
      return true;
    } catch (e) {
      print('❌ ARCore availability check failed: $e');
      print('Make sure ARCore is installed from Google Play Store');
      return false;
    }
  }

  /// Initialize ARCore session for depth capture
  /// This does NOT initialize a separate camera - ARCore handles the camera
  Future<bool> initialize() async {
    if (_initialized) {
      print('ℹ️ AR service already initialized');
      return true;
    }

    try {
      // Initialize ARCore session (it will manage the camera internally)
      final arcoreInitialized = await _channel.invokeMethod<bool>('initialize');
      if (arcoreInitialized != true) {
        print('❌ Failed to initialize ARCore session');
        return false;
      }

      _initialized = true;
      print('✓ AR Depth Service initialized successfully');
      print('ℹ️ ARCore will handle camera access - no separate camera needed');
      return true;
    } on PlatformException catch (e) {
      print('❌ Platform error initializing AR: ${e.code} - ${e.message}');
      if (e.code == 'ARCORE_NOT_INSTALLED') {
        print('Please install ARCore from Google Play Store');
      } else if (e.code == 'DEVICE_NOT_COMPATIBLE') {
        print('Device does not support ARCore');
      }
      return false;
    } catch (e) {
      print('❌ Failed to initialize AR depth service: $e');
      return false;
    }
  }

  /// Start ARCore session with depth tracking enabled
  /// ARCore takes full control of the camera at this point
  Future<void> startArSession() async {
    if (!_initialized) {
      throw StateError('AR service not initialized. Call initialize() first.');
    }

    if (_sessionStarted) {
      print('ℹ️ AR session already running');
      return;
    }

    try {
      await _channel.invokeMethod('startSession');
      _sessionStarted = true;
      print('✓ ARCore depth session started');
      print('ℹ️ Move your device slowly to help ARCore track the environment');
    } on PlatformException catch (e) {
      print('❌ Failed to start ARCore session: ${e.code} - ${e.message}');
      if (e.code == 'CAMERA_NOT_AVAILABLE') {
        print('Camera is being used by another app. Close other camera apps.');
      }
      throw Exception('Could not start ARCore session: ${e.message}');
    }
  }

  /// Get the Flutter texture ID for camera preview
  /// Returns -1 if texture is not available
  Future<int> getPreviewTextureId() async {
    try {
      final textureId = await _channel.invokeMethod<int>('getPreviewTextureId');
      print('ℹ️ Preview texture ID: $textureId');
      return textureId ?? -1;
    } catch (e) {
      print('⚠️ Failed to get preview texture ID: $e');
      return -1;
    }
  }

  /// Capture depth frame from ARCore
  /// Throws exception with specific error message if capture fails
  Future<CaptureResult?> captureDepthFrame() async {
    if (!_initialized) {
      throw StateError('AR service not initialized. Call initialize() first.');
    }

    if (!_sessionStarted) {
      print('ℹ️ Starting AR session automatically...');
      await startArSession();
      // Give ARCore a moment to start tracking
      await Future.delayed(const Duration(milliseconds: 500));
    }

    try {
      // Request depth data from ARCore
      final Map<dynamic, dynamic>? depthResult = await _channel.invokeMethod(
        'captureDepthFrame',
      );

      if (depthResult == null) {
        print('⚠️ No depth data available yet');
        throw Exception(
          'Depth not ready - keep moving device to build depth map',
        );
      }

      // Extract depth data
      final Uint8List? depthBytes = depthResult['depthData'] as Uint8List?;
      final int depthWidth = depthResult['width'] as int? ?? 0;
      final int depthHeight = depthResult['height'] as int? ?? 0;

      if (depthBytes == null || depthWidth == 0 || depthHeight == 0) {
        print('⚠️ Invalid depth data received');
        throw Exception('Invalid depth data - try moving device around');
      }

      // Convert depth bytes to Uint16List (ARCore uses 16-bit depth in mm)
      final depthData = Uint16List.view(depthBytes.buffer);

      print('✓ Captured depth frame: ${depthWidth}x${depthHeight}');
      print('  Depth data size: ${depthData.length} pixels');

      // Sample some depth values for debugging
      if (depthData.length > 100) {
        final centerIdx = (depthHeight ~/ 2) * depthWidth + (depthWidth ~/ 2);
        final centerDepth = depthData[centerIdx];
        print('  Center depth: ${centerDepth}mm (${centerDepth / 1000.0}m)');
      }

      // Get camera intrinsics
      final intrinsics = await _getCameraIntrinsics(depthWidth, depthHeight);

      // Create mock RGB data (grayscale from depth for visualization)
      // In production, you'd extract RGB from ARCore camera image
      final rgbData = _createGrayscaleFromDepth(
        depthData,
        depthWidth,
        depthHeight,
      );

      final depthFrame = DepthFrame(
        depthUint16: depthData,
        width: depthWidth,
        height: depthHeight,
        intrinsics: intrinsics,
      );

      return CaptureResult(
        rgbData: rgbData,
        depthFrame: depthFrame,
        timestamp: DateTime.now(),
      );
    } on PlatformException catch (e) {
      // Convert platform errors to user-friendly messages
      String userMessage;
      if (e.code == 'NOT_TRACKING') {
        userMessage =
            'ARCore not tracking yet. Move device slowly left-right to help track the environment.';
      } else if (e.code == 'DEPTH_NOT_AVAILABLE') {
        userMessage =
            'Depth data not ready. Continue moving device to build depth map.';
      } else if (e.code == 'DEPTH_NOT_READY') {
        userMessage = 'Building depth map... Keep moving device slowly.';
      } else if (e.code == 'NOT_RUNNING') {
        userMessage = 'AR session stopped. Restart app.';
      } else {
        userMessage = e.message ?? 'Failed to capture depth: ${e.code}';
      }

      print('⚠️ Platform error: ${e.code} - ${e.message}');
      throw Exception(userMessage);
    } catch (e) {
      print('❌ Failed to capture depth frame: $e');
      // Re-throw if already formatted, otherwise format it
      if (e is Exception) rethrow;
      throw Exception('Capture failed: $e');
    }
  }

  /// Create grayscale image from depth data for visualization
  /// This is a temporary solution - in production you'd get RGB from ARCore
  Uint8List _createGrayscaleFromDepth(
    Uint16List depthData,
    int width,
    int height,
  ) {
    final rgbData = Uint8List(width * height * 3);

    // Find min/max depth for normalization
    int minDepth = 65535;
    int maxDepth = 0;
    for (int i = 0; i < depthData.length; i++) {
      final depth = depthData[i];
      if (depth > 0) {
        // Ignore invalid depths
        if (depth < minDepth) minDepth = depth;
        if (depth > maxDepth) maxDepth = depth;
      }
    }

    final depthRange = maxDepth - minDepth;

    for (int i = 0; i < depthData.length; i++) {
      final depth = depthData[i];
      // Normalize depth to 0-255 range (closer = brighter)
      final gray = depth > 0 && depthRange > 0
          ? ((255 * (maxDepth - depth)) ~/ depthRange).clamp(0, 255)
          : 0;

      // BGR format for OpenCV compatibility
      rgbData[i * 3] = gray; // B
      rgbData[i * 3 + 1] = gray; // G
      rgbData[i * 3 + 2] = gray; // R
    }

    return rgbData;
  }

  /// Get camera intrinsics from ARCore
  Future<CameraIntrinsics> _getCameraIntrinsics(int width, int height) async {
    if (_cachedIntrinsics != null &&
        _cachedIntrinsics!.width == width &&
        _cachedIntrinsics!.height == height) {
      return _cachedIntrinsics!;
    }

    try {
      // Get intrinsics from ARCore
      final Map<dynamic, dynamic>? intrinsicsMap = await _channel.invokeMethod(
        'getCameraIntrinsics',
      );

      if (intrinsicsMap != null) {
        _cachedIntrinsics = CameraIntrinsics(
          fx: (intrinsicsMap['fx'] as num).toDouble(),
          fy: (intrinsicsMap['fy'] as num).toDouble(),
          cx: (intrinsicsMap['cx'] as num).toDouble(),
          cy: (intrinsicsMap['cy'] as num).toDouble(),
          width: width,
          height: height,
        );
        print('✓ Got camera intrinsics from ARCore');
        print(
          '  fx=${_cachedIntrinsics!.fx.toStringAsFixed(2)}, '
          'fy=${_cachedIntrinsics!.fy.toStringAsFixed(2)}',
        );
        return _cachedIntrinsics!;
      }
    } catch (e) {
      print('⚠️ Could not get intrinsics from ARCore: $e');
    }

    // Fallback: estimate intrinsics (typical phone camera ~66° FOV)
    _cachedIntrinsics = CameraIntrinsics.fromFov(
      fovRadians: 1.15, // ~66 degrees
      width: width,
      height: height,
    );

    print('ℹ️ Using estimated camera intrinsics (FOV-based)');
    return _cachedIntrinsics!;
  }

  /// Stop ARCore session (releases camera)
  Future<void> stopArSession() async {
    if (_sessionStarted) {
      try {
        await _channel.invokeMethod('stopSession');
        _sessionStarted = false;
        print('✓ ARCore session stopped');
      } catch (e) {
        print('⚠️ Error stopping AR session: $e');
      }
    }
  }

  /// Get current tracking status without attempting capture
  /// Returns map with: ready (bool), reason (String), trackingState (String)
  Future<Map<String, dynamic>?> getTrackingStatus() async {
    if (!_sessionStarted) {
      return {
        'ready': false,
        'reason': 'AR session not started',
        'trackingState': 'NOT_STARTED',
      };
    }

    try {
      final Map<dynamic, dynamic>? status = await _channel.invokeMethod(
        'getTrackingStatus',
      );

      if (status != null) {
        return {
          'ready': status['ready'] as bool,
          'reason': status['reason'] as String,
          'trackingState': status['trackingState'] as String,
          'depthAvailable': status['depthAvailable'] as bool? ?? false,
        };
      }
    } catch (e) {
      print('⚠️ Error checking tracking status: $e');
    }

    return null;
  }

  /// Clean up all resources
  Future<void> dispose() async {
    await stopArSession();
    _initialized = false;
    _cachedIntrinsics = null;
    print('✓ AR Depth Service disposed');
  }
}
