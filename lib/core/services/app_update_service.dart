import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_file/open_file.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:version/version.dart';

import '../config/johhnysines.dart';

/// Metadata for an available JohhnySines app release.
@immutable
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.buildNumber,
    required this.downloadUrl,
    required this.sha256,
    required this.notes,
    this.fileName,
    this.isOtaManifest = false,
  });

  final String currentVersion;
  final String latestVersion;
  final int buildNumber;
  final String downloadUrl;
  final String sha256;
  final String notes;
  final String? fileName;
  final bool isOtaManifest;
}

/// Checks https://sanplawir.github.io/johhnysines/version.json for newer app
/// builds, downloads and verifies SHA-256 checksums, and launches the platform
/// installer (auto-restarting on Windows and opening the system installer on
/// Android / Android TV).
class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
  static final RegExp _releaseUrlPattern = RegExp(
    r'^https://github\.com/sanplawir/johhnysines/releases/download/[\w.+-]+/[\w.-]+\.(?:exe|zip|apk|ipa)$',
    caseSensitive: false,
  );
  static final RegExp _otaUrlPattern = RegExp(
    r'^itms-services://\?action=download-manifest&url=https://sanplawir\.github\.io/johhnysines/[\w./-]+\.plist$',
    caseSensitive: false,
  );

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(minutes: 5),
      followRedirects: true,
    ),
  );

  bool _checkedThisSession = false;

  /// Checks for a newer app release. When [manual] is false, runs at most once
  /// per app launch and silently returns null on any network error.
  Future<AppUpdateInfo?> checkForUpdate({bool manual = false}) async {
    if (kIsWeb) return null;
    if (!manual && _checkedThisSession) return null;
    _checkedThisSession = true;

    try {
      final pkg = await PackageInfo.fromPlatform();
      final currentVersion = pkg.version.trim();
      final currentBuild = int.tryParse(pkg.buildNumber.trim()) ?? 0;

      final uri = Uri.parse(JohhnySines.updateManifestUrl).replace(
        queryParameters: <String, String>{
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );
      final response = await _dio.get<Object>(
        uri.toString(),
        options: Options(responseType: ResponseType.plain),
      );
      final raw = response.data?.toString();
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;

      final platformKey = _platformKey();
      if (platformKey == null) return null;
      final section = decoded[platformKey];
      if (section is! Map<String, dynamic>) return null;

      final latestVersion = (section['version'] as String?)?.trim() ?? '';
      final latestBuild = (section['buildNumber'] as num?)?.toInt() ?? 0;
      final notes = (section['notes'] as String?)?.trim() ?? '';
      if (latestVersion.isEmpty) return null;

      if (!_isNewer(
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        latestVersion: latestVersion,
        latestBuild: latestBuild,
      )) {
        return null;
      }

      String? url;
      String? digest;
      bool isOta = false;

      if (Platform.isAndroid) {
        final apks = section['apks'];
        if (apks is Map<String, dynamic>) {
          final pick = await _pickAndroidAsset(apks);
          url = pick?.$1;
          digest = pick?.$2;
        }
        url ??= section['url'] as String?;
        digest ??= section['sha256'] as String?;
      } else if (Platform.isIOS) {
        final ota = section['otaUrl'] as String?;
        if (ota != null && _otaUrlPattern.hasMatch(ota)) {
          url = ota;
          digest = (section['sha256'] as String?) ?? '';
          isOta = true;
        } else {
          url = section['url'] as String?;
          digest = section['sha256'] as String?;
        }
      } else {
        url = section['url'] as String?;
        digest = section['sha256'] as String?;
      }

      if (url == null || url.isEmpty) return null;
      if (!isOta) {
        if (!_releaseUrlPattern.hasMatch(url)) return null;
        if (digest == null || !_sha256Pattern.hasMatch(digest)) return null;
      }

      final fileName = isOta
          ? null
          : Uri.tryParse(url)?.pathSegments.lastOrNull;

      return AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        buildNumber: latestBuild,
        downloadUrl: url,
        sha256: (digest ?? '').toLowerCase(),
        notes: notes,
        fileName: fileName,
        isOtaManifest: isOta,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AppUpdate] Check failed: $e');
      if (manual) rethrow;
      return null;
    }
  }

  /// Downloads the update package (with progress), verifies its SHA-256
  /// checksum, and launches the platform installer.
  ///
  /// On Windows, spawns Inno Setup silently with auto-relaunch and exits the
  /// running process so the installer replaces the app and restarts it.
  /// On Android / Android TV, opens the system package installer UI over the
  /// app so the user confirms Update -> Open.
  Future<void> downloadAndInstall(
    AppUpdateInfo info, {
    required void Function(double? progress, String status) onProgress,
    CancelToken? cancelToken,
  }) async {
    if (Platform.isIOS) {
      final target = info.isOtaManifest
          ? Uri.parse(info.downloadUrl)
          : Uri.parse('${JohhnySines.siteUrl}#downloads');
      await launchUrl(target, mode: LaunchMode.externalApplication);
      return;
    }

    if (Platform.isAndroid) {
      final status = await Permission.requestInstallPackages.status;
      if (!status.isGranted) {
        await Permission.requestInstallPackages.request();
      }
    }

    final dir = await getTemporaryDirectory();
    final safeName =
        (info.fileName != null && info.fileName!.isNotEmpty)
            ? info.fileName!
            : (Platform.isWindows
                  ? 'JohhnySines-Setup-${info.latestVersion}.exe'
                  : 'JohhnySines-${info.latestVersion}.apk');
    final filePath = p.join(dir.path, safeName);
    final file = File(filePath);
    if (await file.exists()) {
      // Reuse already-downloaded file if its SHA-256 already matches.
      onProgress(null, 'Checking existing download...');
      final existingHash = await _sha256Of(file);
      if (existingHash != info.sha256) {
        await file.delete();
      }
    }

    if (!await file.exists()) {
      onProgress(0, 'Downloading JohhnySines v${info.latestVersion}...');
      await _dio.download(
        info.downloadUrl,
        filePath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final pct = (received / total).clamp(0.0, 1.0);
            final gotMb = (received / (1024 * 1024)).toStringAsFixed(1);
            final totalMb = (total / (1024 * 1024)).toStringAsFixed(1);
            onProgress(
              pct,
              'Downloading... ${(pct * 100).round()}% ($gotMb / $totalMb MB)',
            );
          } else {
            final gotMb = (received / (1024 * 1024)).toStringAsFixed(1);
            onProgress(null, 'Downloading... $gotMb MB');
          }
        },
      );
    }

    onProgress(null, 'Verifying SHA-256 checksum...');
    final actualHash = await _sha256Of(file);
    if (actualHash != info.sha256) {
      try {
        await file.delete();
      } catch (_) {}
      throw Exception('Download checksum verification failed. Please retry.');
    }

    onProgress(1, 'Launching installer...');

    if (Platform.isWindows) {
      await Process.start(
        filePath,
        const <String>[
          '/SILENT',
          '/CLOSEAPPLICATIONS',
          '/NORESTART',
        ],
        mode: ProcessStartMode.detached,
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));
      exit(0);
    }

    if (Platform.isAndroid) {
      final result = await OpenFile.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw Exception(
          result.message.isNotEmpty
              ? result.message
              : 'Could not open Android installer.',
        );
      }
      return;
    }

    await launchUrl(
      Uri.parse('${JohhnySines.siteUrl}#downloads'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<(String, String)?> _pickAndroidAsset(Map<String, dynamic> apks) async {
    try {
      final android = await DeviceInfoPlugin().androidInfo;
      for (final abi in android.supportedAbis) {
        final entry = apks[abi];
        if (entry is Map<String, dynamic>) {
          final url = entry['url'] as String?;
          final sha = entry['sha256'] as String?;
          if (url != null && sha != null) return (url, sha);
        }
      }
    } catch (_) {}
    final universal = apks['universal'];
    if (universal is Map<String, dynamic>) {
      final url = universal['url'] as String?;
      final sha = universal['sha256'] as String?;
      if (url != null && sha != null) return (url, sha);
    }
    return null;
  }

  static Future<String> _sha256Of(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  static String? _platformKey() {
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return null;
  }

  static bool _isNewer({
    required String currentVersion,
    required int currentBuild,
    required String latestVersion,
    required int latestBuild,
  }) {
    try {
      final cur = Version.parse(currentVersion.replaceFirst(RegExp(r'^v'), ''));
      final lat = Version.parse(latestVersion.replaceFirst(RegExp(r'^v'), ''));
      if (lat > cur) return true;
      if (lat < cur) return false;
    } catch (_) {
      if (latestVersion != currentVersion) return true;
    }
    return latestBuild > currentBuild;
  }
}
