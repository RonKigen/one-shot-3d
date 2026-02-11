#ifndef SCANNER_H
#define SCANNER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Result structure for mesh generation
 * Memory layout: [vertices (float32 x vertexCount * 3)][indices (uint32 x triangleCount * 3)]
 */
typedef struct {
    uint8_t* buffer;        // Packed buffer containing vertices and indices
    int32_t vertexCount;    // Number of vertices (each vertex has 3 floats: x, y, z)
    int32_t triangleCount;  // Number of triangles (each triangle has 3 indices)
    int32_t colorOffset;    // Offset in buffer where colors start (optional)
} MeshResult;

/**
 * Configuration for mesh generation
 */
typedef struct {
    float depthMin;         // Minimum valid depth in meters (default: 0.15)
    float depthMax;         // Maximum valid depth in meters (default: 2.5)
    float voxelSize;        // Voxel downsampling grid size in meters (default: 0.002)
    float outlierRadius;    // Radius for outlier removal in meters (default: 0.02)
    int32_t outlierNeighbors; // Minimum neighbors for outlier removal (default: 20)
    int32_t poissonDepth;   // Poisson octree depth (default: 8, range: 6-9)
} ScanConfig;

/**
 * Build a 3D mesh from RGB and depth data
 * 
 * @param rgb RGB image data in CV_8UC3 format (BGR order)
 * @param depth Depth data in CV_16UC1 format (millimeters) or Float32 (meters)
 * @param width Image width in pixels
 * @param height Image height in pixels
 * @param fx Focal length X (pixels)
 * @param fy Focal length Y (pixels)
 * @param cx Principal point X (pixels)
 * @param cy Principal point Y (pixels)
 * @param config Processing configuration (can be NULL for defaults)
 * @param depthIsFloat Whether depth is Float32 (true) or Uint16 (false)
 * @return MeshResult with allocated buffer. Caller must free with freeMeshBuffer()
 */
MeshResult* buildMesh(
    const uint8_t* rgb,
    const void* depth,
    int32_t width,
    int32_t height,
    float fx, float fy,
    float cx, float cy,
    const ScanConfig* config,
    bool depthIsFloat
);

/**
 * Free the mesh buffer allocated by buildMesh()
 * CRITICAL: Must be called after copying data to Dart to prevent memory leaks
 */
void freeMeshBuffer(MeshResult* result);

/**
 * Get default scan configuration
 */
ScanConfig getDefaultConfig();

/**
 * Export mesh to .obj file format
 * 
 * @param result MeshResult from buildMesh()
 * @param filepath Output file path
 * @return 0 on success, -1 on error
 */
int32_t exportMeshToObj(const MeshResult* result, const char* filepath);

/**
 * Get the last error message
 */
const char* getLastError();

// ============================================================================
// ADVANCED FEATURES
// ============================================================================

/**
 * Feature 1: Fast preview for real-time visualization (10 FPS)
 * Returns packed float32 array [x,y,z, x,y,z, ...]
 * Skips cleanup for speed - raw point cloud only
 */
uint8_t* fastPreview(
    const uint8_t* rgb,
    const void* depth,
    int32_t width,
    int32_t height,
    float fx, float fy,
    float cx, float cy,
    float depthMin,
    float depthMax,
    bool depthIsFloat,
    int32_t* outPointCount
);

/**
 * Feature 2: Ray-mesh intersection for measurement tools
 * Returns closest vertex index, or -1 if no hit
 */
int32_t intersectMeshRay(
    const MeshResult* mesh,
    const float* rayOrigin,    // [x, y, z]
    const float* rayDirection, // [x, y, z] normalized
    float* outHitPoint         // [x, y, z] output
);

/**
 * Feature 2: Calculate distance between two 3D points
 */
float getDistance(const float* p1, const float* p2);

/**
 * Feature 2: Calculate area of triangle defined by 3 points
 */
float getTriangleArea(const float* p1, const float* p2, const float* p3);

/**
 * Feature 2: Calculate bounding box volume
 */
float getBoundingVolume(const MeshResult* mesh);

/**
 * Feature 3: Add backfill plane to close 2.5D mesh
 * Detects silhouette edges and caps with planar triangulation
 */
void addBackfill(MeshResult* mesh, float depthThreshold);

/**
 * Feature 4: Filter mesh by depth threshold (background removal)
 * Returns new mesh with only vertices within [depthMin, depthMax]
 * 
 * MEMORY OWNERSHIP: Caller must call freeMeshBuffer() on returned pointer
 */
MeshResult* filterByDepth(
    const MeshResult* mesh,
    float depthMin,
    float depthMax
);

/**
 * Feature 5: Stitch two scans using ICP registration
 * Returns merged mesh from multiple viewpoints
 * 
 * MEMORY OWNERSHIP: Caller must call freeMeshBuffer() on returned pointer
 * 
 * @param scan1 First scan
 * @param scan2 Second scan to align with scan1
 * @param maxIterations Maximum ICP iterations (typically 15-30)
 * @param approximateRotationDegrees Initial rotation guess (e.g., 90.0 for 90° rotation)
 */
MeshResult* stitchMeshes(
    const MeshResult* scan1,
    const MeshResult* scan2,
    int32_t maxIterations,
    float approximateRotationDegrees
);

/**
 * Feature 6: Simplify mesh using quadric error decimation
 * Reduces face count while preserving shape
 * 
 * MEMORY OWNERSHIP: Caller must call freeMeshBuffer() on returned pointer
 */
MeshResult* simplifyMesh(
    const MeshResult* mesh,
    int32_t targetFaceCount
);

/**
 * Free buffer allocated by fastPreview
 */
void freePreviewBuffer(uint8_t* buffer);

#ifdef __cplusplus
}
#endif

#endif // SCANNER_H
