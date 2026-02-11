import 'dart:typed_data';

/// 3D mesh data structure
class Mesh {
  /// Vertex positions (x, y, z) in world space (meters)
  /// Length = vertexCount * 3
  final Float32List vertices;

  /// Triangle indices (v0, v1, v2)
  /// Length = triangleCount * 3
  final Uint32List indices;

  final int vertexCount;
  final int triangleCount;

  /// Optional vertex colors (r, g, b) normalized to [0, 1]
  final Float32List? colors;

  /// Optional vertex normals (nx, ny, nz) normalized
  final Float32List? normals;

  Mesh({
    required this.vertices,
    required this.indices,
    required this.vertexCount,
    required this.triangleCount,
    this.colors,
    this.normals,
  });

  /// Calculate bounding box
  MeshBounds get bounds {
    if (vertices.isEmpty) {
      return MeshBounds.zero();
    }

    double minX = vertices[0];
    double maxX = vertices[0];
    double minY = vertices[1];
    double maxY = vertices[1];
    double minZ = vertices[2];
    double maxZ = vertices[2];

    for (int i = 0; i < vertexCount; i++) {
      final x = vertices[i * 3 + 0];
      final y = vertices[i * 3 + 1];
      final z = vertices[i * 3 + 2];

      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z < minZ) minZ = z;
      if (z > maxZ) maxZ = z;
    }

    return MeshBounds(
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
      minZ: minZ,
      maxZ: maxZ,
    );
  }

  /// Calculate mesh statistics
  MeshStats get stats {
    final bounds = this.bounds;
    final volume = bounds.width * bounds.height * bounds.depth;

    return MeshStats(
      vertexCount: vertexCount,
      triangleCount: triangleCount,
      bounds: bounds,
      estimatedVolume: volume,
    );
  }

  /// Export to .obj format string
  String toObjString() {
    final buffer = StringBuffer();

    buffer.writeln('# One-Shot 3D Scanner Lite');
    buffer.writeln('# Vertices: $vertexCount');
    buffer.writeln('# Faces: $triangleCount');
    buffer.writeln();

    // Write vertices
    for (int i = 0; i < vertexCount; i++) {
      final x = vertices[i * 3 + 0];
      final y = vertices[i * 3 + 1];
      final z = vertices[i * 3 + 2];
      buffer.writeln('v $x $y $z');
    }

    buffer.writeln();

    // Write faces (OBJ is 1-indexed)
    for (int i = 0; i < triangleCount; i++) {
      final v0 = indices[i * 3 + 0] + 1;
      final v1 = indices[i * 3 + 1] + 1;
      final v2 = indices[i * 3 + 2] + 1;
      buffer.writeln('f $v0 $v1 $v2');
    }

    return buffer.toString();
  }
}

/// Mesh bounding box
class MeshBounds {
  final double minX, maxX;
  final double minY, maxY;
  final double minZ, maxZ;

  MeshBounds({
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.minZ,
    required this.maxZ,
  });

  factory MeshBounds.zero() {
    return MeshBounds(minX: 0, maxX: 0, minY: 0, maxY: 0, minZ: 0, maxZ: 0);
  }

  double get width => maxX - minX;
  double get height => maxY - minY;
  double get depth => maxZ - minZ;

  double get centerX => (minX + maxX) / 2;
  double get centerY => (minY + maxY) / 2;
  double get centerZ => (minZ + maxZ) / 2;

  @override
  String toString() {
    return 'MeshBounds(w: ${width.toStringAsFixed(3)}m, '
        'h: ${height.toStringAsFixed(3)}m, '
        'd: ${depth.toStringAsFixed(3)}m)';
  }
}

/// Mesh statistics
class MeshStats {
  final int vertexCount;
  final int triangleCount;
  final MeshBounds bounds;
  final double estimatedVolume;

  MeshStats({
    required this.vertexCount,
    required this.triangleCount,
    required this.bounds,
    required this.estimatedVolume,
  });

  String get formattedVertexCount {
    if (vertexCount >= 1000) {
      return '${(vertexCount / 1000).toStringAsFixed(1)}k';
    }
    return '$vertexCount';
  }

  String get formattedTriangleCount {
    if (triangleCount >= 1000) {
      return '${(triangleCount / 1000).toStringAsFixed(1)}k';
    }
    return '$triangleCount';
  }

  @override
  String toString() {
    return 'MeshStats(vertices: $formattedVertexCount, '
        'triangles: $formattedTriangleCount, '
        'volume: ${estimatedVolume.toStringAsFixed(4)}m³)';
  }
}
