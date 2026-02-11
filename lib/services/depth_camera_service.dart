import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import '../models/camera_intrinsics.dart';

/// Depth frame captured from device (ARCore/ARKit)
class DepthFrame {
  final Uint16List? depthUint16; // Android DEPTH16 (millimeters)
  final Float32List? depthFloat32; // iOS ARKit (meters)
  final int width;
  final int height;
  final CameraIntrinsics intrinsics;

  DepthFrame({
    this.depthUint16,
    this.depthFloat32,
    required this.width,
    required this.height,
    required this.intrinsics,
  }) : assert(
         depthUint16 != null || depthFloat32 != null,
         'Either depthUint16 or depthFloat32 must be provided',
       );

  bool get isFloat => depthFloat32 != null;
}

/// RGB+Depth capture result
class CaptureResult {
  final Uint8List rgbData; // BGR format (OpenCV compatible)
  final DepthFrame depthFrame;
  final DateTime timestamp;

  CaptureResult({
    required this.rgbData,
    required this.depthFrame,
    required this.timestamp,
  });
}

/// Service for capturing RGB + depth from device cameras
/// Uses platform channels to access ARCore (Android) and ARKit (iOS)
class DepthCameraService {
  static const MethodChannel _channel = MethodChannel(
    'com.oneshot3d/depth_camera',
  );

  static final DepthCameraService _instance = DepthCameraService._internal();
  factory DepthCameraService() => _instance;
  DepthCameraService._internal();

  bool _initialized = false;
  StreamController<CaptureResult>? _frameController;

  /// Initialize the depth camera session
  Future<bool> initialize() async {
    if (_initialized) return true;

    try {
      final result = await _channel.invokeMethod<bool>('initialize');
      _initialized = result ?? false;

      if (_initialized) {
        _setupFrameListener();
      }

      return _initialized;
    } catch (e) {
      print('Failed to initialize depth camera: $e');
      return false;
    }
  }

  /// Check if depth camera is available on this device
  Future<bool> isDepthAvailable() async {
    try {
      final result = await _channel.invokeMethod<bool>('isDepthAvailable');
      return result ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Start camera preview session
  Future<void> startSession() async {
    if (!_initialized) {
      throw StateError('Camera not initialized');
    }

    await _channel.invokeMethod('startSession');
  }

  /// Stop camera preview session
  Future<void> stopSession() async {
    await _channel.invokeMethod('stopSession');
  }

  /// Capture a single RGB+Depth frame
  Future<CaptureResult?> captureFrame() async {
    if (!_initialized) return null;

    try {
      final result = await _channel.invokeMethod<Map>('captureFrame');
      if (result == null) return null;

      return _parseFrameData(result);
    } catch (e) {
      print('Capture failed: $e');
      return null;
    }
  }

  /// Stream of continuous depth frames (for preview)
  Stream<CaptureResult> get frameStream {
    _frameController ??= StreamController<CaptureResult>.broadcast();
    return _frameController!.stream;
  }

  /// Setup listener for continuous frame stream
  void _setupFrameListener() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFrameAvailable') {
        final frameData = call.arguments as Map;
        final captureResult = _parseFrameData(frameData);
        if (captureResult != null) {
          _frameController?.add(captureResult);
        }
      }
    });
  }

  /// Parse frame data from native platform
  CaptureResult? _parseFrameData(Map data) {
    try {
      final rgbData = data['rgb'] as Uint8List;
      final width = data['width'] as int;
      final height = data['height'] as int;

      // Intrinsics
      final fx = (data['fx'] as num).toDouble();
      final fy = (data['fy'] as num).toDouble();
      final cx = (data['cx'] as num).toDouble();
      final cy = (data['cy'] as num).toDouble();

      final intrinsics = CameraIntrinsics(
        fx: fx,
        fy: fy,
        cx: cx,
        cy: cy,
        width: width,
        height: height,
      );

      // Depth data (platform-specific format)
      Uint16List? depthUint16;
      Float32List? depthFloat32;

      if (data.containsKey('depthUint16')) {
        depthUint16 = data['depthUint16'] as Uint16List;
      } else if (data.containsKey('depthFloat32')) {
        depthFloat32 = data['depthFloat32'] as Float32List;
      } else {
        return null;
      }

      final depthFrame = DepthFrame(
        depthUint16: depthUint16,
        depthFloat32: depthFloat32,
        width: width,
        height: height,
        intrinsics: intrinsics,
      );

      return CaptureResult(
        rgbData: rgbData,
        depthFrame: depthFrame,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      print('Failed to parse frame data: $e');
      return null;
    }
  }

  /// Release resources
  Future<void> dispose() async {
    await stopSession();
    await _frameController?.close();
    _frameController = null;
    _initialized = false;
  }
}
