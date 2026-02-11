import 'dart:async';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'ar_depth_service.dart';

/// Represents the scanning capability of the current device
enum ScanCapability {
  /// Device supports ARCore with Depth API - full scanning mode available
  depthSupported,

  /// Device does not support required features - viewer mode only
  notSupported,

  /// Capability check in progress
  checking,

  /// Capability check failed - assume not supported
  error,
}

/// Service for checking and caching device AR/depth capabilities
///
/// This is the single source of truth for capability-based UI branching.
/// Results are cached locally to avoid repeated checks on every launch.
class AppCapabilities {
  static const String _cacheKey = 'depth_capability_supported';
  static const String _lastCheckKey = 'depth_capability_last_check';
  static const Duration _cacheValidity = Duration(days: 7);

  final ArDepthService _arDepthService;
  SharedPreferences? _prefs;

  ScanCapability _currentCapability = ScanCapability.checking;
  DateTime? _lastCheckTime;

  AppCapabilities(this._arDepthService);

  /// Get the current capability status
  ScanCapability get capability => _currentCapability;

  /// Check if full scanning mode is available
  bool get canScan => _currentCapability == ScanCapability.depthSupported;

  /// Check if we should show viewer-only mode
  bool get isViewerOnly =>
      _currentCapability == ScanCapability.notSupported ||
      _currentCapability == ScanCapability.error;

  /// Initialize and check device capabilities
  ///
  /// This is the main entry point called on app startup.
  /// It will:
  /// 1. Check cached results (if recent enough)
  /// 2. Perform fresh capability check if needed
  /// 3. Update UI state accordingly
  Future<ScanCapability> checkCapabilities({bool forceRefresh = false}) async {
    try {
      _prefs ??= await SharedPreferences.getInstance();

      // Check cache first (unless force refresh requested)
      if (!forceRefresh) {
        final cached = await _getCachedCapability();
        if (cached != null) {
          _currentCapability = cached;
          return cached;
        }
      }

      // Perform fresh check
      _currentCapability = ScanCapability.checking;

      // Platform check - only Android supports ARCore depth currently
      if (!Platform.isAndroid) {
        _currentCapability = ScanCapability.notSupported;
        await _cacheCapability(false);
        return ScanCapability.notSupported;
      }

      // Check ARCore availability and depth support
      final isAvailable = await _arDepthService.checkArAvailability();

      if (isAvailable) {
        _currentCapability = ScanCapability.depthSupported;
        await _cacheCapability(true);
      } else {
        _currentCapability = ScanCapability.notSupported;
        await _cacheCapability(false);
      }

      return _currentCapability;
    } catch (e) {
      print('❌ Capability check error: $e');
      _currentCapability = ScanCapability.error;
      // Don't cache errors - allow retry next time
      return ScanCapability.error;
    }
  }

  /// Get cached capability result if valid
  Future<ScanCapability?> _getCachedCapability() async {
    final prefs = _prefs;
    if (prefs == null) return null;

    final lastCheckMillis = prefs.getInt(_lastCheckKey);
    if (lastCheckMillis == null) return null;

    _lastCheckTime = DateTime.fromMillisecondsSinceEpoch(lastCheckMillis);
    final age = DateTime.now().difference(_lastCheckTime!);

    // Cache expired?
    if (age > _cacheValidity) {
      return null;
    }

    // Get cached result
    final isSupported = prefs.getBool(_cacheKey);
    if (isSupported == null) return null;

    print(
      '✓ Using cached capability: ${isSupported ? "Depth Supported" : "Not Supported"} (age: ${age.inHours}h)',
    );

    return isSupported
        ? ScanCapability.depthSupported
        : ScanCapability.notSupported;
  }

  /// Cache capability result
  Future<void> _cacheCapability(bool isSupported) async {
    final prefs = _prefs;
    if (prefs == null) return;

    await prefs.setBool(_cacheKey, isSupported);
    await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
    _lastCheckTime = DateTime.now();

    print(
      '✓ Cached capability result: ${isSupported ? "Depth Supported" : "Not Supported"}',
    );
  }

  /// Clear cached capabilities (useful for debugging or after app update)
  Future<void> clearCache() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
    await prefs.remove(_lastCheckKey);
    _lastCheckTime = null;
    print('✓ Capability cache cleared');
  }

  /// Get user-friendly capability status message
  String getStatusMessage() {
    switch (_currentCapability) {
      case ScanCapability.depthSupported:
        return 'Device supports 3D scanning';
      case ScanCapability.notSupported:
        return 'Device does not support depth sensing';
      case ScanCapability.checking:
        return 'Checking device capabilities...';
      case ScanCapability.error:
        return 'Unable to determine device capabilities';
    }
  }

  /// Get detailed capability info for debugging
  Map<String, dynamic> getDebugInfo() {
    return {
      'capability': _currentCapability.toString(),
      'canScan': canScan,
      'isViewerOnly': isViewerOnly,
      'lastCheck': _lastCheckTime?.toIso8601String() ?? 'never',
      'platform': Platform.operatingSystem,
    };
  }
}
