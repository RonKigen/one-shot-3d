import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

/// Native scan configuration matching C++ ScanConfig struct
final class ScanConfig extends ffi.Struct {
  @ffi.Float()
  external double depthMin;

  @ffi.Float()
  external double depthMax;

  @ffi.Float()
  external double voxelSize;

  @ffi.Float()
  external double outlierRadius;

  @ffi.Int32()
  external int outlierNeighbors;

  @ffi.Int32()
  external int poissonDepth;

  factory ScanConfig.allocate({
    double depthMin = 0.15,
    double depthMax = 2.5,
    double voxelSize = 0.002,
    double outlierRadius = 0.02,
    int outlierNeighbors = 20,
    int poissonDepth = 8,
  }) {
    final ptr = calloc<ScanConfig>();
    ptr.ref.depthMin = depthMin;
    ptr.ref.depthMax = depthMax;
    ptr.ref.voxelSize = voxelSize;
    ptr.ref.outlierRadius = outlierRadius;
    ptr.ref.outlierNeighbors = outlierNeighbors;
    ptr.ref.poissonDepth = poissonDepth;
    return ptr.ref;
  }
}

/// Native mesh result matching C++ MeshResult struct
final class NativeMeshResult extends ffi.Struct {
  external ffi.Pointer<ffi.Uint8> buffer;

  @ffi.Int32()
  external int vertexCount;

  @ffi.Int32()
  external int triangleCount;

  @ffi.Int32()
  external int colorOffset;
}

/// Native function signatures
typedef BuildMeshNative =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<ffi.Uint8> rgb,
      ffi.Pointer<ffi.Void> depth,
      ffi.Int32 width,
      ffi.Int32 height,
      ffi.Float fx,
      ffi.Float fy,
      ffi.Float cx,
      ffi.Float cy,
      ffi.Pointer<ScanConfig> config,
      ffi.Bool depthIsFloat,
    );

typedef BuildMeshDart =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<ffi.Uint8> rgb,
      ffi.Pointer<ffi.Void> depth,
      int width,
      int height,
      double fx,
      double fy,
      double cx,
      double cy,
      ffi.Pointer<ScanConfig> config,
      bool depthIsFloat,
    );

typedef FreeMeshBufferNative =
    ffi.Void Function(ffi.Pointer<NativeMeshResult> result);
typedef FreeMeshBufferDart =
    void Function(ffi.Pointer<NativeMeshResult> result);

typedef GetDefaultConfigNative = ScanConfig Function();
typedef GetDefaultConfigDart = ScanConfig Function();

typedef ExportMeshToObjNative =
    ffi.Int32 Function(
      ffi.Pointer<NativeMeshResult> result,
      ffi.Pointer<Utf8> filepath,
    );
typedef ExportMeshToObjDart =
    int Function(
      ffi.Pointer<NativeMeshResult> result,
      ffi.Pointer<Utf8> filepath,
    );

typedef GetLastErrorNative = ffi.Pointer<Utf8> Function();
typedef GetLastErrorDart = ffi.Pointer<Utf8> Function();

// ============================================================================
// ADVANCED FEATURES FFI BINDINGS
// ============================================================================

/// Feature 1: Fast preview
typedef FastPreviewNative =
    ffi.Pointer<ffi.Uint8> Function(
      ffi.Pointer<ffi.Uint8> rgb,
      ffi.Pointer<ffi.Void> depth,
      ffi.Int32 width,
      ffi.Int32 height,
      ffi.Float fx,
      ffi.Float fy,
      ffi.Float cx,
      ffi.Float cy,
      ffi.Float depthMin,
      ffi.Float depthMax,
      ffi.Bool depthIsFloat,
      ffi.Pointer<ffi.Int32> outPointCount,
    );

typedef FastPreviewDart =
    ffi.Pointer<ffi.Uint8> Function(
      ffi.Pointer<ffi.Uint8> rgb,
      ffi.Pointer<ffi.Void> depth,
      int width,
      int height,
      double fx,
      double fy,
      double cx,
      double cy,
      double depthMin,
      double depthMax,
      bool depthIsFloat,
      ffi.Pointer<ffi.Int32> outPointCount,
    );

typedef FreePreviewBufferNative =
    ffi.Void Function(ffi.Pointer<ffi.Uint8> buffer);
typedef FreePreviewBufferDart = void Function(ffi.Pointer<ffi.Uint8> buffer);

/// Feature 2: Ray intersection and measurements
typedef IntersectMeshRayNative =
    ffi.Int32 Function(
      ffi.Pointer<NativeMeshResult> mesh,
      ffi.Pointer<ffi.Float> rayOrigin,
      ffi.Pointer<ffi.Float> rayDirection,
      ffi.Pointer<ffi.Float> outHitPoint,
    );

typedef IntersectMeshRayDart =
    int Function(
      ffi.Pointer<NativeMeshResult> mesh,
      ffi.Pointer<ffi.Float> rayOrigin,
      ffi.Pointer<ffi.Float> rayDirection,
      ffi.Pointer<ffi.Float> outHitPoint,
    );

typedef GetDistanceNative =
    ffi.Float Function(ffi.Pointer<ffi.Float> p1, ffi.Pointer<ffi.Float> p2);

typedef GetDistanceDart =
    double Function(ffi.Pointer<ffi.Float> p1, ffi.Pointer<ffi.Float> p2);

typedef GetTriangleAreaNative =
    ffi.Float Function(
      ffi.Pointer<ffi.Float> p1,
      ffi.Pointer<ffi.Float> p2,
      ffi.Pointer<ffi.Float> p3,
    );

typedef GetTriangleAreaDart =
    double Function(
      ffi.Pointer<ffi.Float> p1,
      ffi.Pointer<ffi.Float> p2,
      ffi.Pointer<ffi.Float> p3,
    );

typedef GetBoundingVolumeNative =
    ffi.Float Function(ffi.Pointer<NativeMeshResult> mesh);

typedef GetBoundingVolumeDart =
    double Function(ffi.Pointer<NativeMeshResult> mesh);

/// Feature 3: Backfill
typedef AddBackfillNative =
    ffi.Void Function(
      ffi.Pointer<NativeMeshResult> mesh,
      ffi.Float depthThreshold,
    );

typedef AddBackfillDart =
    void Function(ffi.Pointer<NativeMeshResult> mesh, double depthThreshold);

/// Feature 4: Depth filtering
typedef FilterByDepthNative =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> mesh,
      ffi.Float depthMin,
      ffi.Float depthMax,
    );

typedef FilterByDepthDart =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> mesh,
      double depthMin,
      double depthMax,
    );

/// Feature 5: ICP stitching (updated with rotation angle parameter)
typedef StitchMeshesNative =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> scan1,
      ffi.Pointer<NativeMeshResult> scan2,
      ffi.Int32 maxIterations,
      ffi.Float approximateRotationDegrees,
    );

typedef StitchMeshesDart =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> scan1,
      ffi.Pointer<NativeMeshResult> scan2,
      int maxIterations,
      double approximateRotationDegrees,
    );

/// Feature 6: Mesh simplification
typedef SimplifyMeshNative =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> mesh,
      ffi.Int32 targetFaceCount,
    );

typedef SimplifyMeshDart =
    ffi.Pointer<NativeMeshResult> Function(
      ffi.Pointer<NativeMeshResult> mesh,
      int targetFaceCount,
    );

/// FFI bindings to native scanner library
class ScannerBindings {
  final ffi.DynamicLibrary _lib;

  late final BuildMeshDart buildMesh;
  late final FreeMeshBufferDart freeMeshBuffer;
  late final GetDefaultConfigDart getDefaultConfig;
  late final ExportMeshToObjDart exportMeshToObj;
  late final GetLastErrorDart getLastError;

  // Advanced features
  late final FastPreviewDart fastPreview;
  late final FreePreviewBufferDart freePreviewBuffer;
  late final IntersectMeshRayDart intersectMeshRay;
  late final GetDistanceDart getDistance;
  late final GetTriangleAreaDart getTriangleArea;
  late final GetBoundingVolumeDart getBoundingVolume;
  late final AddBackfillDart addBackfill;
  late final FilterByDepthDart filterByDepth;
  late final StitchMeshesDart stitchMeshes;
  late final SimplifyMeshDart simplifyMesh;

  ScannerBindings(this._lib) {
    buildMesh = _lib
        .lookup<ffi.NativeFunction<BuildMeshNative>>('buildMesh')
        .asFunction();

    freeMeshBuffer = _lib
        .lookup<ffi.NativeFunction<FreeMeshBufferNative>>('freeMeshBuffer')
        .asFunction();

    getDefaultConfig = _lib
        .lookup<ffi.NativeFunction<GetDefaultConfigNative>>('getDefaultConfig')
        .asFunction();

    exportMeshToObj = _lib
        .lookup<ffi.NativeFunction<ExportMeshToObjNative>>('exportMeshToObj')
        .asFunction();

    getLastError = _lib
        .lookup<ffi.NativeFunction<GetLastErrorNative>>('getLastError')
        .asFunction();

    // Load advanced feature bindings
    fastPreview = _lib
        .lookup<ffi.NativeFunction<FastPreviewNative>>('fastPreview')
        .asFunction();

    freePreviewBuffer = _lib
        .lookup<ffi.NativeFunction<FreePreviewBufferNative>>(
          'freePreviewBuffer',
        )
        .asFunction();

    intersectMeshRay = _lib
        .lookup<ffi.NativeFunction<IntersectMeshRayNative>>('intersectMeshRay')
        .asFunction();

    getDistance = _lib
        .lookup<ffi.NativeFunction<GetDistanceNative>>('getDistance')
        .asFunction();

    getTriangleArea = _lib
        .lookup<ffi.NativeFunction<GetTriangleAreaNative>>('getTriangleArea')
        .asFunction();

    getBoundingVolume = _lib
        .lookup<ffi.NativeFunction<GetBoundingVolumeNative>>(
          'getBoundingVolume',
        )
        .asFunction();

    addBackfill = _lib
        .lookup<ffi.NativeFunction<AddBackfillNative>>('addBackfill')
        .asFunction();

    filterByDepth = _lib
        .lookup<ffi.NativeFunction<FilterByDepthNative>>('filterByDepth')
        .asFunction();

    stitchMeshes = _lib
        .lookup<ffi.NativeFunction<StitchMeshesNative>>('stitchMeshes')
        .asFunction();

    simplifyMesh = _lib
        .lookup<ffi.NativeFunction<SimplifyMeshNative>>('simplifyMesh')
        .asFunction();
  }

  /// Load the native library for the current platform
  static ScannerBindings load() {
    ffi.DynamicLibrary lib;

    if (Platform.isAndroid) {
      lib = ffi.DynamicLibrary.open('libscanner.so');
    } else if (Platform.isIOS) {
      lib = ffi.DynamicLibrary.process(); // Framework is statically linked
    } else if (Platform.isWindows) {
      lib = ffi.DynamicLibrary.open('scanner.dll');
    } else if (Platform.isLinux) {
      lib = ffi.DynamicLibrary.open('libscanner.so');
    } else if (Platform.isMacOS) {
      lib = ffi.DynamicLibrary.open('libscanner.dylib');
    } else {
      throw UnsupportedError('Platform not supported');
    }

    return ScannerBindings(lib);
  }
}

/// Helper to allocate native array from Dart list
extension Uint8ListPointer on Uint8List {
  ffi.Pointer<ffi.Uint8> allocatePointer() {
    final ptr = calloc<ffi.Uint8>(length);
    final nativeData = ptr.asTypedList(length);
    nativeData.setAll(0, this);
    return ptr;
  }
}

extension Uint16ListPointer on Uint16List {
  ffi.Pointer<ffi.Uint16> allocatePointer() {
    final ptr = calloc<ffi.Uint16>(length);
    final nativeData = ptr.asTypedList(length);
    nativeData.setAll(0, this);
    return ptr;
  }
}

extension Float32ListPointer on Float32List {
  ffi.Pointer<ffi.Float> allocatePointer() {
    final ptr = calloc<ffi.Float>(length);
    final nativeData = ptr.asTypedList(length);
    nativeData.setAll(0, this);
    return ptr;
  }
}
