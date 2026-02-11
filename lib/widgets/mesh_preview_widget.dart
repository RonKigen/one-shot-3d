import 'package:flutter/material.dart';
import 'package:flutter_3d_controller/flutter_3d_controller.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import '../models/mesh.dart';

/// Modern 3D mesh preview widget using flutter_3d_controller
/// Converts mesh data to OBJ format and renders with full 3D capabilities
class MeshPreviewWidget extends StatefulWidget {
  final Mesh mesh;
  final Color wireframeColor;
  final Color backgroundColor;
  final bool showStats;

  const MeshPreviewWidget({
    super.key,
    required this.mesh,
    this.wireframeColor = Colors.cyan,
    this.backgroundColor = Colors.black,
    this.showStats = true,
  });

  @override
  State<MeshPreviewWidget> createState() => _MeshPreviewWidgetState();
}

class _MeshPreviewWidgetState extends State<MeshPreviewWidget> {
  String? _modelPath;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _createTemporaryObjFile();
  }

  Future<void> _createTemporaryObjFile() async {
    try {
      // Get temporary directory
      final tempDir = await getTemporaryDirectory();
      final objFile = File('${tempDir.path}/temp_scan.obj');

      // Convert mesh to OBJ format and write to file
      final objContent = widget.mesh.toObjString();
      await objFile.writeAsString(objContent);

      setState(() {
        _modelPath = objFile.path;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to create 3D model: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: widget.backgroundColor,
      child: Stack(
        children: [
          // 3D Model Viewer
          if (_modelPath != null && !_isLoading)
            Flutter3DViewer.obj(
              src: _modelPath!,
              scale: 1.0,
              cameraX: 0,
              cameraY: 0,
              cameraZ: 5,
              onProgress: (progress) {
                // Loading progress handled by controller listener
              },
              onLoad: (modelAddress) {
                setState(() {
                  _isLoading = false;
                });
              },
              onError: (error) {
                setState(() {
                  _error = error;
                  _isLoading = false;
                });
              },
            )
          else if (_isLoading)
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: widget.wireframeColor),
                  const SizedBox(height: 16),
                  Text(
                    'Loading 3D model...',
                    style: TextStyle(color: widget.wireframeColor),
                  ),
                ],
              ),
            )
          else if (_error != null)
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error, color: Colors.red, size: 64),
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.red),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),

          // Stats overlay
          if (widget.showStats && _modelPath != null)
            Positioned(top: 16, left: 16, child: _buildStatsOverlay()),

          // Controls
          Positioned(bottom: 16, left: 0, right: 0, child: _buildControls()),
        ],
      ),
    );
  }

  Widget _buildStatsOverlay() {
    final stats = widget.mesh.stats;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: widget.wireframeColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '3D Model Stats',
            style: TextStyle(
              color: widget.wireframeColor,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 8),
          _buildStatRow('Vertices', '${stats.vertexCount}'),
          _buildStatRow('Triangles', '${stats.triangleCount}'),
          _buildStatRow(
            'Size',
            '${stats.bounds.width.toStringAsFixed(1)} × '
                '${stats.bounds.height.toStringAsFixed(1)} × '
                '${stats.bounds.depth.toStringAsFixed(1)} cm',
          ),
          _buildStatRow(
            'Volume',
            '${(stats.estimatedVolume * 1000).toStringAsFixed(1)} cm³',
          ),
        ],
      ),
    );
  }

  Widget _buildStatRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              '$label:',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildControls() {
    if (_modelPath == null || _error != null) return const SizedBox.shrink();

    return Center(
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(25),
          border: Border.all(
            color: widget.wireframeColor.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildControlButton(
              icon: Icons.refresh,
              tooltip: 'Refresh View',
              onPressed: () {
                setState(() {
                  _isLoading = true;
                });
                _createTemporaryObjFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onPressed,
          child: Container(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, color: widget.wireframeColor, size: 20),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    // Clean up temporary file
    if (_modelPath != null) {
      try {
        File(_modelPath!).delete().catchError((_) => File(_modelPath!));
      } catch (_) {}
    }

    super.dispose();
  }
}
