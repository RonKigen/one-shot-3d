import 'dart:math';

/// Camera intrinsic parameters for back-projection
/// These values define the pinhole camera model used to convert
/// 2D pixels + depth → 3D world coordinates
class CameraIntrinsics {
  /// Focal length in X direction (pixels)
  final double fx;

  /// Focal length in Y direction (pixels)
  final double fy;

  /// Principal point X (pixels) - typically image width / 2
  final double cx;

  /// Principal point Y (pixels) - typically image height / 2
  final double cy;

  /// Image width (pixels)
  final int width;

  /// Image height (pixels)
  final int height;

  CameraIntrinsics({
    required this.fx,
    required this.fy,
    required this.cx,
    required this.cy,
    required this.width,
    required this.height,
  });

  /// Create from field of view (FOV) in radians
  factory CameraIntrinsics.fromFov({
    required double fovRadians,
    required int width,
    required int height,
  }) {
    // f = (imageSize / 2) / tan(fov / 2)
    final fx = (width / 2.0) / (tan(fovRadians / 2.0));
    final fy = fx; // Assume square pixels

    return CameraIntrinsics(
      fx: fx,
      fy: fy,
      cx: width / 2.0,
      cy: height / 2.0,
      width: width,
      height: height,
    );
  }

  /// Typical iPhone 12 Pro LiDAR intrinsics (example)
  factory CameraIntrinsics.iphone12ProLidar() {
    return CameraIntrinsics(
      fx: 256.0,
      fy: 256.0,
      cx: 128.0,
      cy: 96.0,
      width: 256,
      height: 192,
    );
  }

  /// Typical Android ToF intrinsics (example, device-specific)
  factory CameraIntrinsics.androidToF() {
    return CameraIntrinsics(
      fx: 320.0,
      fy: 320.0,
      cx: 320.0,
      cy: 240.0,
      width: 640,
      height: 480,
    );
  }

  @override
  String toString() {
    return 'CameraIntrinsics(fx: $fx, fy: $fy, cx: $cx, cy: $cy, '
        'resolution: ${width}x$height)';
  }
}
