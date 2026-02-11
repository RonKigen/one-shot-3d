import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'scanner_bindings.dart';
import '../models/mesh.dart';
import '../models/camera_intrinsics.dart';

/// High-level scanner service with isolate-based processing
/// Prevents UI jank by running C++ mesh generation in background
class ScannerService {
  static final ScannerService _instance = ScannerService._internal();
  factory ScannerService() => _instance;
  ScannerService._internal();

  late final ScannerBindings _bindings;
  bool _initialized = false;

  /// Initialize the native library
  Future<void> initialize() async {
    if (_initialized) return;

    try {
      _bindings = ScannerBindings.load();
      _initialized = true;
    } catch (e) {
      throw Exception('Failed to initialize scanner: $e');
    }
  }

  /// Generate mesh from RGB + depth in a background isolate
  /// This prevents blocking the UI thread during the 500-800ms processing
  Future<Mesh?> scanFrame({
    required Uint8List rgbData,
    required dynamic depthData, // Uint16List or Float32List
    required int width,
    required int height,
    required CameraIntrinsics intrinsics,
    ScanConfigData? config,
  }) async {
    if (!_initialized) {
      throw StateError('Scanner not initialized. Call initialize() first.');
    }

    // Package data for isolate
    final scanRequest = _ScanRequest(
      rgbData: rgbData,
      depthData: depthData,
      width: width,
      height: height,
      intrinsics: intrinsics,
      config: config,
    );

    try {
      // Run mesh generation in compute isolate
      final result = await Isolate.run(() => _scanIsolate(scanRequest));
      return result;
    } catch (e) {
      print('Scan failed: $e');
      return null;
    }
  }

  /// Isolate entry point for mesh generation
  static Mesh? _scanIsolate(_ScanRequest request) {
    // Load bindings in isolate
    final bindings = ScannerBindings.load();

    // Allocate native memory
    final rgbPtr = request.rgbData.allocatePointer();

    ffi.Pointer<ffi.Void> depthPtr;
    bool depthIsFloat = false;

    if (request.depthData is Uint16List) {
      depthPtr = (request.depthData as Uint16List).allocatePointer().cast();
      depthIsFloat = false;
    } else if (request.depthData is Float32List) {
      depthPtr = (request.depthData as Float32List).allocatePointer().cast();
      depthIsFloat = true;
    } else {
      throw ArgumentError('Depth data must be Uint16List or Float32List');
    }

    ffi.Pointer<ScanConfig>? configPtr;
    if (request.config != null) {
      configPtr = calloc<ScanConfig>();
      configPtr.ref.depthMin = request.config!.depthMin;
      configPtr.ref.depthMax = request.config!.depthMax;
      configPtr.ref.voxelSize = request.config!.voxelSize;
      configPtr.ref.outlierRadius = request.config!.outlierRadius;
      configPtr.ref.outlierNeighbors = request.config!.outlierNeighbors;
      configPtr.ref.poissonDepth = request.config!.poissonDepth;
    }

    try {
      // Call native mesh generation
      final resultPtr = bindings.buildMesh(
        rgbPtr,
        depthPtr,
        request.width,
        request.height,
        request.intrinsics.fx,
        request.intrinsics.fy,
        request.intrinsics.cx,
        request.intrinsics.cy,
        configPtr ?? ffi.nullptr,
        depthIsFloat,
      );

      if (resultPtr == ffi.nullptr) {
        final errorPtr = bindings.getLastError();
        final error = errorPtr.toDartString();
        throw Exception('Native mesh generation failed: $error');
      }

      final result = resultPtr.ref;

      // Copy vertex data
      final vertexCount = result.vertexCount;
      final triangleCount = result.triangleCount;

      final vertices = Float32List(vertexCount * 3);
      final verticesPtr = result.buffer.cast<ffi.Float>();
      for (int i = 0; i < vertexCount * 3; i++) {
        vertices[i] = verticesPtr[i];
      }

      // Copy index data
      final indices = Uint32List(triangleCount * 3);
      final indicesPtr = result.buffer
          .elementAt(vertexCount * 3 * ffi.sizeOf<ffi.Float>())
          .cast<ffi.Uint32>();
      for (int i = 0; i < triangleCount * 3; i++) {
        indices[i] = indicesPtr[i];
      }

      // Free native memory IMMEDIATELY after copying
      bindings.freeMeshBuffer(resultPtr);

      // Create mesh object
      return Mesh(
        vertices: vertices,
        indices: indices,
        vertexCount: vertexCount,
        triangleCount: triangleCount,
      );
    } finally {
      // Clean up all allocated memory
      calloc.free(rgbPtr);
      calloc.free(depthPtr);
      if (configPtr != null) {
        calloc.free(configPtr);
      }
    }
  }

  /// Export mesh to .obj file
  Future<bool> exportToObj(Mesh mesh, String filepath) async {
    if (!_initialized) return false;

    // Reconstruct native result for export
    final resultPtr = calloc<NativeMeshResult>();
    resultPtr.ref.vertexCount = mesh.vertexCount;
    resultPtr.ref.triangleCount = mesh.triangleCount;

    // Allocate and copy buffer
    final bufferSize = mesh.vertices.lengthInBytes + mesh.indices.lengthInBytes;
    final bufferPtr = calloc<ffi.Uint8>(bufferSize);

    final verticesPtr = bufferPtr.cast<ffi.Float>();
    for (int i = 0; i < mesh.vertices.length; i++) {
      verticesPtr[i] = mesh.vertices[i];
    }

    final indicesPtr = bufferPtr
        .elementAt(mesh.vertices.lengthInBytes)
        .cast<ffi.Uint32>();
    for (int i = 0; i < mesh.indices.length; i++) {
      indicesPtr[i] = mesh.indices[i];
    }

    resultPtr.ref.buffer = bufferPtr;

    final filepathPtr = filepath.toNativeUtf8();

    try {
      final result = _bindings.exportMeshToObj(resultPtr, filepathPtr);
      return result == 0;
    } finally {
      calloc.free(filepathPtr);
      calloc.free(bufferPtr);
      calloc.free(resultPtr);
    }
  }

  /// Get default scan configuration
  ScanConfigData getDefaultConfig() {
    if (!_initialized) {
      return ScanConfigData();
    }

    final config = _bindings.getDefaultConfig();
    return ScanConfigData(
      depthMin: config.depthMin,
      depthMax: config.depthMax,
      voxelSize: config.voxelSize,
      outlierRadius: config.outlierRadius,
      outlierNeighbors: config.outlierNeighbors,
      poissonDepth: config.poissonDepth,
    );
  }

  // ============================================================================
  // ADVANCED FEATURES
  // ============================================================================

  /// Feature 1: Fast preview for real-time visualization (10 FPS target)
  Future<Float32List?> fastPreview({
    required Uint8List rgbData,
    required dynamic depthData,
    required int width,
    required int height,
    required CameraIntrinsics intrinsics,
    double depthMin = 0.15,
    double depthMax = 2.5,
  }) async {
    if (!_initialized) return null;

    try {
      final rgbPtr = rgbData.allocatePointer();

      ffi.Pointer<ffi.Void> depthPtr;
      bool depthIsFloat = false;

      if (depthData is Uint16List) {
        depthPtr = (depthData as Uint16List).allocatePointer().cast();
      } else if (depthData is Float32List) {
        depthPtr = (depthData as Float32List).allocatePointer().cast();
        depthIsFloat = true;
      } else {
        throw ArgumentError('Depth data must be Uint16List or Float32List');
      }

      final pointCountPtr = calloc<ffi.Int32>();

      final resultPtr = _bindings.fastPreview(
        rgbPtr,
        depthPtr,
        width,
        height,
        intrinsics.fx,
        intrinsics.fy,
        intrinsics.cx,
        intrinsics.cy,
        depthMin,
        depthMax,
        depthIsFloat,
        pointCountPtr,
      );

      if (resultPtr == ffi.nullptr) {
        return null;
      }

      final pointCount = pointCountPtr.value;
      final points = Float32List(pointCount * 3);
      final floatPtr = resultPtr.cast<ffi.Float>();

      for (int i = 0; i < pointCount * 3; i++) {
        points[i] = floatPtr[i];
      }

      _bindings.freePreviewBuffer(resultPtr);
      calloc.free(rgbPtr);
      calloc.free(depthPtr);
      calloc.free(pointCountPtr);

      return points;
    } catch (e) {
      print('Fast preview failed: $e');
      return null;
    }
  }

  /// Feature 2: Cast ray and measure distances
  Future<Map<String, dynamic>?> measureMesh({
    required Mesh mesh,
    required List<double> rayOrigin, // [x, y, z]
    required List<double> rayDirection, // [x, y, z]
  }) async {
    if (!_initialized) return null;

    try {
      // Reconstruct native mesh
      final resultPtr = _meshToNative(mesh);
      final originPtr = calloc<ffi.Float>(3);
      final directionPtr = calloc<ffi.Float>(3);
      final hitPointPtr = calloc<ffi.Float>(3);

      for (int i = 0; i < 3; i++) {
        originPtr[i] = rayOrigin[i];
        directionPtr[i] = rayDirection[i];
      }

      final hitIdx = _bindings.intersectMeshRay(
        resultPtr,
        originPtr,
        directionPtr,
        hitPointPtr,
      );

      if (hitIdx < 0) {
        calloc.free(originPtr);
        calloc.free(directionPtr);
        calloc.free(hitPointPtr);
        _freeNativeMesh(resultPtr);
        return null;
      }

      final hitPoint = [hitPointPtr[0], hitPointPtr[1], hitPointPtr[2]];

      final distance = _bindings.getDistance(originPtr, hitPointPtr);
      final volume = _bindings.getBoundingVolume(resultPtr);

      calloc.free(originPtr);
      calloc.free(directionPtr);
      calloc.free(hitPointPtr);
      _freeNativeMesh(resultPtr);

      return {
        'hitIndex': hitIdx,
        'hitPoint': hitPoint,
        'distance': distance,
        'volume': volume,
      };
    } catch (e) {
      print('Measure mesh failed: $e');
      return null;
    }
  }

  /// Feature 4: Filter mesh by depth range
  Future<Mesh?> filterMeshByDepth({
    required Mesh mesh,
    required double depthMin,
    required double depthMax,
  }) async {
    if (!_initialized) return null;

    try {
      final meshPtr = _meshToNative(mesh);
      final filteredPtr = _bindings.filterByDepth(meshPtr, depthMin, depthMax);

      if (filteredPtr == ffi.nullptr) {
        _freeNativeMesh(meshPtr);
        return null;
      }

      final result = _nativeToMesh(filteredPtr);
      _bindings.freeMeshBuffer(filteredPtr);
      _freeNativeMesh(meshPtr);

      return result;
    } catch (e) {
      print('Filter mesh failed: $e');
      return null;
    }
  }

  /// Feature 5: Stitch two meshes using ICP (updated with rotation angle)
  Future<Mesh?> stitchMeshes({
    required Mesh scan1,
    required Mesh scan2,
    int maxIterations = 20,
    double approximateRotationDegrees = 90.0,
  }) async {
    if (!_initialized) return null;

    try {
      final mesh1Ptr = _meshToNative(scan1);
      final mesh2Ptr = _meshToNative(scan2);

      final stitchedPtr = _bindings.stitchMeshes(
        mesh1Ptr,
        mesh2Ptr,
        maxIterations,
        approximateRotationDegrees,
      );

      if (stitchedPtr == ffi.nullptr) {
        _freeNativeMesh(mesh1Ptr);
        _freeNativeMesh(mesh2Ptr);
        return null;
      }

      final result = _nativeToMesh(stitchedPtr);
      _bindings.freeMeshBuffer(stitchedPtr);
      _freeNativeMesh(mesh1Ptr);
      _freeNativeMesh(mesh2Ptr);

      return result;
    } catch (e) {
      print('Stitch meshes failed: $e');
      return null;
    }
  }

  /// Feature 6: Simplify mesh
  Future<Mesh?> simplifyMesh({
    required Mesh mesh,
    required int targetFaceCount,
  }) async {
    if (!_initialized) return null;

    try {
      final meshPtr = _meshToNative(mesh);
      final simplifiedPtr = _bindings.simplifyMesh(meshPtr, targetFaceCount);

      if (simplifiedPtr == ffi.nullptr) {
        _freeNativeMesh(meshPtr);
        return null;
      }

      final result = _nativeToMesh(simplifiedPtr);
      _bindings.freeMeshBuffer(simplifiedPtr);
      _freeNativeMesh(meshPtr);

      return result;
    } catch (e) {
      print('Simplify mesh failed: $e');
      return null;
    }
  }

  // Helper: Convert Dart mesh to native pointer
  ffi.Pointer<NativeMeshResult> _meshToNative(Mesh mesh) {
    final resultPtr = calloc<NativeMeshResult>();
    resultPtr.ref.vertexCount = mesh.vertexCount;
    resultPtr.ref.triangleCount = mesh.triangleCount;

    final bufferSize = mesh.vertices.lengthInBytes + mesh.indices.lengthInBytes;
    final bufferPtr = calloc<ffi.Uint8>(bufferSize);

    final verticesPtr = bufferPtr.cast<ffi.Float>();
    for (int i = 0; i < mesh.vertices.length; i++) {
      verticesPtr[i] = mesh.vertices[i];
    }

    final indicesPtr = bufferPtr
        .elementAt(mesh.vertices.lengthInBytes)
        .cast<ffi.Uint32>();
    for (int i = 0; i < mesh.indices.length; i++) {
      indicesPtr[i] = mesh.indices[i];
    }

    resultPtr.ref.buffer = bufferPtr;
    return resultPtr;
  }

  // Helper: Convert native pointer to Dart mesh
  Mesh _nativeToMesh(ffi.Pointer<NativeMeshResult> resultPtr) {
    final result = resultPtr.ref;
    final vertexCount = result.vertexCount;
    final triangleCount = result.triangleCount;

    final vertices = Float32List(vertexCount * 3);
    final verticesPtr = result.buffer.cast<ffi.Float>();
    for (int i = 0; i < vertexCount * 3; i++) {
      vertices[i] = verticesPtr[i];
    }

    final indices = Uint32List(triangleCount * 3);
    final indicesPtr = result.buffer
        .elementAt(vertexCount * 3 * ffi.sizeOf<ffi.Float>())
        .cast<ffi.Uint32>();
    for (int i = 0; i < triangleCount * 3; i++) {
      indices[i] = indicesPtr[i];
    }

    return Mesh(
      vertices: vertices,
      indices: indices,
      vertexCount: vertexCount,
      triangleCount: triangleCount,
    );
  }

  // Helper: Free native mesh (only buffer and struct, not content)
  void _freeNativeMesh(ffi.Pointer<NativeMeshResult> resultPtr) {
    calloc.free(resultPtr.ref.buffer);
    calloc.free(resultPtr);
  }
}

/// Dart-side scan configuration (matches native ScanConfig)
class ScanConfigData {
  final double depthMin;
  final double depthMax;
  final double voxelSize;
  final double outlierRadius;
  final int outlierNeighbors;
  final int poissonDepth;

  ScanConfigData({
    this.depthMin = 0.15,
    this.depthMax = 2.5,
    this.voxelSize = 0.002,
    this.outlierRadius = 0.02,
    this.outlierNeighbors = 20,
    this.poissonDepth = 8,
  });
}

/// Internal request object for isolate communication
class _ScanRequest {
  final Uint8List rgbData;
  final dynamic depthData;
  final int width;
  final int height;
  final CameraIntrinsics intrinsics;
  final ScanConfigData? config;

  _ScanRequest({
    required this.rgbData,
    required this.depthData,
    required this.width,
    required this.height,
    required this.intrinsics,
    this.config,
  });
}
