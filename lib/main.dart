import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import 'services/scanner_service.dart';
import 'services/ar_depth_service.dart';
import 'services/app_capabilities.dart';
import 'models/mesh.dart';
import 'widgets/mesh_preview_widget.dart';
import 'screens/viewer_mode_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize scanner service
  final scanner = ScannerService();
  await scanner.initialize();

  runApp(const OneShotScannerApp());
}

/// Splash screen that checks device capabilities and routes appropriately
class CapabilityCheckScreen extends StatefulWidget {
  const CapabilityCheckScreen({super.key});

  @override
  State<CapabilityCheckScreen> createState() => _CapabilityCheckScreenState();
}

class _CapabilityCheckScreenState extends State<CapabilityCheckScreen> {
  late final AppCapabilities _capabilities;
  bool _isChecking = true;
  String _statusMessage = 'Checking device capabilities...';

  @override
  void initState() {
    super.initState();
    _capabilities = AppCapabilities(ArDepthService());
    _checkCapabilities();
  }

  Future<void> _checkCapabilities() async {
    await Future.delayed(const Duration(milliseconds: 500)); // Brief splash

    await _capabilities.checkCapabilities();

    setState(() {
      _statusMessage = _capabilities.getStatusMessage();
      _isChecking = false;
    });

    // Navigate to appropriate screen after brief delay
    await Future.delayed(const Duration(milliseconds: 800));

    if (!mounted) return;

    if (_capabilities.canScan) {
      // Full scanner mode
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const ScannerHomePage()),
      );
    } else {
      // Viewer-only mode
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const ViewerModeScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.deepPurple,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // App Icon
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.view_in_ar,
                size: 60,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),

            // App Title
            const Text(
              'One-Shot 3D Scanner',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Lite Edition',
              style: TextStyle(fontSize: 16, color: Colors.white70),
            ),
            const SizedBox(height: 48),

            // Loading Indicator
            if (_isChecking) ...[
              const CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
              const SizedBox(height: 16),
            ],

            // Status Message
            Text(
              _statusMessage,
              style: const TextStyle(fontSize: 14, color: Colors.white70),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class OneShotScannerApp extends StatelessWidget {
  const OneShotScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'One-Shot 3D Scanner',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      // Start with capability check screen (splash)
      home: const CapabilityCheckScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class ScannerHomePage extends StatefulWidget {
  const ScannerHomePage({super.key});

  @override
  State<ScannerHomePage> createState() => _ScannerHomePageState();
}

class _ScannerHomePageState extends State<ScannerHomePage> {
  final _arDepthService = ArDepthService();
  final _scanner = ScannerService();

  bool _isInitialized = false;
  bool _isScanning = false;
  bool _depthAvailable = false;
  bool _isTrackingReady = false;
  int _trackingSeconds = 0; // How long we've been tracking
  int _previewTextureId = -1; // Flutter texture ID for camera preview
  Mesh? _currentMesh;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _initializeCamera();
  }

  Future<void> _initializeCamera() async {
    // Request camera permissions
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      setState(() {
        _statusMessage = 'Camera permission required';
      });
      return;
    }

    // Check ARCore availability
    final arAvailable = await _arDepthService.checkArAvailability();

    setState(() {
      _depthAvailable = arAvailable;
      if (!arAvailable) {
        _statusMessage =
            'ARCore not supported on this device. Please ensure ARCore is installed and your device supports it.';
      }
    });

    if (arAvailable) {
      final initialized = await _arDepthService.initialize();

      if (initialized) {
        // Start the AR session immediately so tracking can begin
        try {
          await _arDepthService.startArSession();

          // Get the preview texture ID for camera feed display
          final textureId = await _arDepthService.getPreviewTextureId();

          setState(() {
            _isInitialized = true;
            _previewTextureId = textureId;
            _statusMessage =
                'AR Session started. Move device slowly to track...';
          });
          // Start tracking status polling
          _pollTrackingStatus();
        } catch (e) {
          setState(() {
            _isInitialized = false;
            _statusMessage = 'Failed to start AR session: $e';
          });
        }
      } else {
        setState(() {
          _isInitialized = false;
          _statusMessage = 'Failed to initialize AR session';
        });
      }
    }
  }

  /// Poll tracking status every 500ms until ready
  /// Considers device "ready" after tracking stably for 3+ seconds
  Future<void> _pollTrackingStatus() async {
    int attempts = 0;
    const maxAttempts = 60; // 30 seconds max
    bool wasTracking = false;

    while (_isInitialized && mounted && attempts < maxAttempts) {
      attempts++;
      final status = await _arDepthService.getTrackingStatus();

      if (status != null) {
        final ready = status['ready'] as bool;
        final trackingState = status['trackingState'] as String;
        final depthAvailable = status['depthAvailable'] as bool? ?? false;
        final isTracking = trackingState == 'TRACKING';

        // Count how long we've been tracking
        if (isTracking) {
          _trackingSeconds++;
          wasTracking = true;
        } else {
          _trackingSeconds = 0;
        }

        // Ready conditions:
        // 1. Both tracking AND depth confirmed ready, OR
        // 2. Tracking stable for 6+ poll cycles (3 seconds at 500ms)
        final canCapture = ready || (isTracking && _trackingSeconds >= 6);

        if (mounted) {
          setState(() {
            _isTrackingReady = canCapture;
            if (canCapture) {
              if (depthAvailable) {
                _statusMessage =
                    '✓ Ready! Point at object and tap camera button.';
              } else {
                _statusMessage =
                    '✓ Ready! (Depth building - capture may take a moment)\n'
                    'Point at textured surfaces, not blank walls.';
              }
            } else if (isTracking) {
              _statusMessage =
                  'Building depth map... (${_trackingSeconds * 500}ms)\n'
                  'Move device slowly to help ARCore see the scene.';
            } else {
              _statusMessage =
                  'Looking for features...\n'
                  'Point at objects with texture (avoid blank walls).';
            }
          });
        }

        // Exit if fully ready (tracking + depth)
        if (ready) break;

        // Also exit if we've been tracking 6+ seconds (allow user to try capture)
        if (canCapture) break;
      }

      await Future.delayed(const Duration(milliseconds: 500));
    }

    // If timed out without any tracking
    if (!wasTracking && mounted) {
      setState(() {
        _statusMessage =
            'Could not establish tracking.\n'
            'Ensure good lighting and point at textured surfaces.';
      });
    }
  }

  Future<void> _captureAndScan() async {
    if (!_isInitialized || _isScanning) return;

    setState(() {
      _isScanning = true;
      _statusMessage = 'Capturing depth frame...';
    });

    try {
      // Capture frame with AR depth service
      final capture = await _arDepthService.captureDepthFrame();

      if (capture == null) {
        setState(() {
          _statusMessage =
              'Capture returned no data. Try restarting AR session.';
          _isScanning = false;
        });
        return;
      }

      setState(() {
        _statusMessage = 'Depth captured! Processing mesh (10-15 seconds)...';
      });

      // Generate mesh (runs in isolate - CPU intensive)
      final mesh = await _scanner.scanFrame(
        rgbData: capture.rgbData,
        depthData:
            capture.depthFrame.depthUint16 ?? capture.depthFrame.depthFloat32!,
        width: capture.depthFrame.width,
        height: capture.depthFrame.height,
        intrinsics: capture.depthFrame.intrinsics,
      );

      setState(() {
        _currentMesh = mesh;
        _isScanning = false;
        if (mesh != null) {
          _statusMessage = 'Scan complete: ${mesh.stats}';
        } else {
          _statusMessage = 'Mesh generation failed - insufficient depth data';
        }
      });
    } catch (e) {
      // Display a helpful error message based on the error type
      setState(() {
        final errorMsg = e.toString().replaceFirst('Exception: ', '');

        // Provide actionable guidance based on common errors
        if (errorMsg.contains('depth') || errorMsg.contains('DEPTH')) {
          _statusMessage =
              '$errorMsg\n\n'
              'Tips: Move the device slowly, point at textured surfaces.';
        } else if (errorMsg.contains('tracking') ||
            errorMsg.contains('TRACKING')) {
          _statusMessage =
              '$errorMsg\n\n'
              'Try moving the device left-right to help ARCore.';
        } else {
          _statusMessage = errorMsg;
        }
        _isScanning = false;
        // Reset tracking so user can try again after moving device more
        _isTrackingReady = false;
        _trackingSeconds = 0;
        // Resume polling to get ready again
        _pollTrackingStatus();
      });
    }
  }

  Future<void> _exportMesh() async {
    if (_currentMesh == null) return;

    try {
      // Get documents directory
      final directory = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filepath = '${directory.path}/scan_$timestamp.obj';

      // Export using native C++ function
      final success = await _scanner.exportToObj(_currentMesh!, filepath);

      if (success) {
        setState(() {
          _statusMessage = 'Exported to: $filepath';
        });

        // Show share dialog
        _showShareDialog(filepath);
      } else {
        setState(() {
          _statusMessage = 'Export failed';
        });
      }
    } catch (e) {
      setState(() {
        _statusMessage = 'Export error: $e';
      });
    }
  }

  void _showShareDialog(String filepath) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mesh Exported'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Saved to:\n$filepath'),
            const SizedBox(height: 16),
            Text(
              _currentMesh!.stats.toString(),
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              Share.shareXFiles([XFile(filepath)], text: 'One-Shot 3D Scan');
            },
            child: const Text('Share'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('One-Shot 3D Scanner'),
        backgroundColor: Colors.deepPurple,
        actions: [
          if (_currentMesh != null)
            IconButton(
              icon: const Icon(Icons.save),
              onPressed: _exportMesh,
              tooltip: 'Export .obj',
            ),
        ],
      ),
      body: Column(
        children: [
          // Status bar
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: _isTrackingReady ? Colors.green.shade900 : Colors.black87,
            child: Text(
              _statusMessage ?? 'Initializing...',
              style: const TextStyle(color: Colors.white, fontSize: 13),
              textAlign: TextAlign.center,
              maxLines: 3,
            ),
          ),

          // Main content
          Expanded(child: _buildMainContent()),

          // Controls
          _buildControls(),
        ],
      ),
    );
  }

  /// Builds the camera preview widget using TextureRegistry
  Widget _buildCameraPreview() {
    // If we have a valid texture ID, show the camera preview
    if (_previewTextureId > 0) {
      return Texture(textureId: _previewTextureId);
    }

    // Fallback: Show dark gradient while waiting for texture
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1a1a2e), Color(0xFF16213e), Color(0xFF0f0f23)],
        ),
      ),
      child: const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: Colors.white54),
            SizedBox(height: 16),
            Text(
              'Starting camera preview...',
              style: TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainContent() {
    // Show mesh preview if we have a scanned mesh
    if (_currentMesh != null) {
      return MeshPreviewWidget(
        mesh: _currentMesh!,
        wireframeColor: Colors.purpleAccent,
        backgroundColor: Colors.black,
        showStats: true,
      );
    }

    // Show camera preview with AR overlay
    return Stack(
      fit: StackFit.expand,
      children: [
        // Camera preview background
        _buildCameraPreview(),

        // Status overlay when not initialized
        if (!_isInitialized)
          Container(
            color: Colors.black.withValues(alpha: 0.7),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: 16),
                  Text(
                    _depthAvailable
                        ? 'Initializing depth camera...'
                        : 'Depth camera not available',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),

        // AR targeting overlay when initialized
        if (_isInitialized)
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Tracking status indicator
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  margin: const EdgeInsets.only(bottom: 24),
                  decoration: BoxDecoration(
                    color: _isTrackingReady
                        ? Colors.green.withValues(alpha: 0.3)
                        : Colors.orange.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _isTrackingReady ? Colors.green : Colors.orange,
                      width: 2,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isTrackingReady ? Icons.check_circle : Icons.radar,
                        color: _isTrackingReady ? Colors.green : Colors.orange,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _isTrackingReady ? 'READY TO SCAN' : 'TRACKING...',
                        style: TextStyle(
                          color: _isTrackingReady
                              ? Colors.green
                              : Colors.orange,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),

                // Targeting reticle
                _buildTargetingReticle(),

                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _isTrackingReady
                        ? 'Tap the camera button to scan'
                        : 'Move device slowly to initialize tracking',
                    style: const TextStyle(fontSize: 16, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'Point at an object 15cm - 2.5m away',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
                if (!_isTrackingReady) ...[
                  const SizedBox(height: 16),
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.orange,
                    ),
                  ),
                ],
              ],
            ),
          ),

        // Scanning overlay
        if (_isScanning)
          Container(
            color: Colors.black.withValues(alpha: 0.7),
            child: const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: Colors.deepPurple),
                  SizedBox(height: 16),
                  Text(
                    'Processing depth data...',
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Builds the AR targeting reticle overlay
  Widget _buildTargetingReticle() {
    final color = _isTrackingReady ? Colors.deepPurple : Colors.white38;
    const size = 120.0;
    const cornerLength = 30.0;
    const thickness = 3.0;

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ReticlePainter(
          color: color,
          cornerLength: cornerLength,
          thickness: thickness,
        ),
        child: Center(
          child: Icon(
            Icons.view_in_ar,
            size: 48,
            color: color.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }

  Widget _buildControls() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.black87,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          if (_currentMesh != null)
            ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  _currentMesh = null;
                  _statusMessage = 'Ready to scan';
                });
              },
              icon: const Icon(Icons.refresh),
              label: const Text('New Scan'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
              ),
            ),

          FloatingActionButton.large(
            onPressed: _isInitialized && !_isScanning && _isTrackingReady
                ? _captureAndScan
                : null,
            backgroundColor: _isScanning
                ? Colors.grey
                : (_isTrackingReady ? Colors.deepPurple : Colors.grey.shade700),
            child: _isScanning
                ? const CircularProgressIndicator(color: Colors.white)
                : Icon(
                    Icons.camera_alt,
                    size: 36,
                    color: _isTrackingReady ? Colors.white : Colors.white38,
                  ),
          ),

          if (_currentMesh != null)
            ElevatedButton.icon(
              onPressed: _exportMesh,
              icon: const Icon(Icons.share),
              label: const Text('Export'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
              ),
            )
          else
            const SizedBox(width: 120), // Spacer for symmetry
        ],
      ),
    );
  }

  @override
  void dispose() {
    _arDepthService.dispose();
    super.dispose();
  }
}

/// Custom painter for the AR targeting reticle corners
class _ReticlePainter extends CustomPainter {
  final Color color;
  final double cornerLength;
  final double thickness;

  _ReticlePainter({
    required this.color,
    required this.cornerLength,
    required this.thickness,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = thickness
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Top-left corner
    canvas.drawLine(Offset(0, cornerLength), const Offset(0, 0), paint);
    canvas.drawLine(const Offset(0, 0), Offset(cornerLength, 0), paint);

    // Top-right corner
    canvas.drawLine(
      Offset(size.width - cornerLength, 0),
      Offset(size.width, 0),
      paint,
    );
    canvas.drawLine(
      Offset(size.width, 0),
      Offset(size.width, cornerLength),
      paint,
    );

    // Bottom-right corner
    canvas.drawLine(
      Offset(size.width, size.height - cornerLength),
      Offset(size.width, size.height),
      paint,
    );
    canvas.drawLine(
      Offset(size.width, size.height),
      Offset(size.width - cornerLength, size.height),
      paint,
    );

    // Bottom-left corner
    canvas.drawLine(
      Offset(cornerLength, size.height),
      Offset(0, size.height),
      paint,
    );
    canvas.drawLine(
      Offset(0, size.height),
      Offset(0, size.height - cornerLength),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ReticlePainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.cornerLength != cornerLength ||
        oldDelegate.thickness != thickness;
  }
}
