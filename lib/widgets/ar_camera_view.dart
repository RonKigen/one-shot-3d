import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// AR Camera View widget that provides OpenGL context for ARCore
/// This creates a platform view that hosts ARCore's rendering surface
class ArCameraView extends StatefulWidget {
  final VoidCallback? onViewCreated;

  const ArCameraView({super.key, this.onViewCreated});

  @override
  State<ArCameraView> createState() => _ArCameraViewState();
}

class _ArCameraViewState extends State<ArCameraView> {
  static const MethodChannel _channel = MethodChannel(
    'com.oneshot3d/arcore_depth',
  );

  @override
  Widget build(BuildContext context) {
    // Create a platform view for ARCore
    return AndroidView(
      viewType: 'com.oneshot3d/arcore_view',
      onPlatformViewCreated: _onPlatformViewCreated,
      creationParamsCodec: const StandardMessageCodec(),
    );
  }

  void _onPlatformViewCreated(int viewId) {
    print('✓ AR View created with ID: $viewId');
    // Notify that the view is ready
    widget.onViewCreated?.call();
  }

  @override
  void dispose() {
    // Clean up when view is destroyed
    super.dispose();
  }
}
