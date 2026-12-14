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
import '../network/http_defaults.dart';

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
/// Human-readable failure thrown on manual update checks when all manifest
/// sources fail.
class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  static const String _rawManifestFallbackUrl =
      'https://raw.githubusercontent.com/sanplawir/johhnysines/main/version.json';
  static const String _githubLatestReleaseApiUrl =
      'https://api.github.com/repos/sanplawir/johhnysines/releases/latest';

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
      headers: const <String, String>{
        'User-Agent': kDefaultBrowserUserAgent,
        'Accept': 'application/json',
      },
    ),
  );

  bool _checkedThisSession = false;
  Future<AppUpdateInfo?>? _inFlightCheck;

  /// Normalizes a raw version/build pair where Windows or Android manifests may
  /// pack `+build` inside [rawVersion] instead of [rawBuildNumber].
  @visibleForTesting
  static ({String version, int build}) normalizeVersionAndBuild(
    String rawVersion,
    String rawBuildNumber,
  ) {
    final trimmed = rawVersion.trim();
    final plusIdx = trimmed.indexOf('+');
    final cleanVersion =
        (plusIdx >= 0 ? trimmed.substring(0, plusIdx) : trimmed).trim();
    final embeddedBuild = plusIdx >= 0
        ? (int.tryParse(trimmed.substring(plusIdx + 1).trim()) ?? 0)
        : 0;
    final parsedBuild = int.tryParse(rawBuildNumber.trim()) ?? 0;
    return (
      version: cleanVersion.isEmpty ? '0.0.0' : cleanVersion,
      build: parsedBuild > 0 ? parsedBuild : embeddedBuild,
    );
  }

  /// Checks for a newer app release. When [manual] is false, runs at most once
  /// per app launch and silently returns null on any network error.
  Future<AppUpdateInfo?> checkForUpdate({
    bool manual = false,
    Dio? client,
    @visibleForTesting String? overrideVersion,
    @visibleForTesting String? overrideBuildNumber,
    @visibleForTesting String? overridePlatformKey,
    @visibleForTesting List<String>? overrideAndroidAbis,
  }) {
    if (kIsWeb) return Future<AppUpdateInfo?>.value(null);
    if (!manual && _checkedThisSession) {
      return Future<AppUpdateInfo?>.value(null);
    }
    final pending = _inFlightCheck;
    if (pending != null) return pending;

    _checkedThisSession = true;
    final run = _checkForUpdateInternal(
      manual: manual,
      dio: client ?? _dio,
      overrideVersion: overrideVersion,
      overrideBuildNumber: overrideBuildNumber,
      overridePlatformKey: overridePlatformKey,
      overrideAndroidAbis: overrideAndroidAbis,
    );
    _inFlightCheck = run.whenComplete(() => _inFlightCheck = null);
    return _inFlightCheck!;
  }

  Future<AppUpdateInfo?> _checkForUpdateInternal({
    required bool manual,
    required Dio dio,
    String? overrideVersion,
    String? overrideBuildNumber,
    String? overridePlatformKey,
    List<String>? overrideAndroidAbis,
  }) async {
    try {
      String rawVersion;
      String rawBuild;
      if (overrideVersion != null) {
        rawVersion = overrideVersion;
        rawBuild = overrideBuildNumber ?? '0';
      } else {
        final pkg = await PackageInfo.fromPlatform();
        rawVersion = pkg.version;
        rawBuild = pkg.buildNumber;
      }
      final normalized = normalizeVersionAndBuild(rawVersion, rawBuild);
      final currentVersion = normalized.version;
      final currentBuild = normalized.build;

      final platformKey = overridePlatformKey ?? _platformKey();
      if (platformKey == null) return null;

      Object? lastError;

      // Tier 1 & 2: Static manifest JSON (GitHub Pages primary, raw repo fallback).
      for (final manifestUrl in <String>[
        JohhnySines.updateManifestUrl,
        _rawManifestFallbackUrl,
      ]) {
        try {
          final uri = Uri.parse(manifestUrl).replace(
            queryParameters: <String, String>{
              't': '${DateTime.now().millisecondsSinceEpoch}',
            },
          );
          final response = await dio.get<Object>(
            uri.toString(),
            options: Options(
              responseType: ResponseType.plain,
              receiveTimeout: const Duration(seconds: 12),
            ),
          );
          final parsed = await _parseManifestPayload(
            response.data,
            platformKey: platformKey,
            currentVersion: currentVersion,
            currentBuild: currentBuild,
            overrideAndroidAbis: overrideAndroidAbis,
          );
          if (parsed.validPayload) return parsed.info;
        } catch (e) {
          lastError = e;
        }
      }

      // Tier 3: GitHub Releases API fallback if both static manifests failed.
      try {
        final response = await dio.get<Object>(
          _githubLatestReleaseApiUrl,
          options: Options(
            responseType: ResponseType.plain,
            receiveTimeout: const Duration(seconds: 12),
            headers: const <String, String>{
              'Accept': 'application/vnd.github+json',
              'User-Agent': kDefaultBrowserUserAgent,
            },
          ),
        );
        final info = await _parseGitHubReleasePayload(
          response.data,
          platformKey: platformKey,
          currentVersion: currentVersion,
          currentBuild: currentBuild,
          overrideAndroidAbis: overrideAndroidAbis,
        );
        return info;
      } catch (e) {
        lastError = e;
      }

      if (manual && lastError != null) {
        throw const UpdateCheckException(
          'Unable to reach update servers. Check your internet connection and try again.',
        );
      }
      return null;
    } catch (e) {
      if (kDebugMode) debugPrint('[AppUpdate] Check failed: $e');
      if (manual) {
        if (e is UpdateCheckException) rethrow;
        throw const UpdateCheckException(
          'Unable to reach update servers. Check your internet connection and try again.',
        );
      }
      return null;
    }
  }

  Future<({bool validPayload, AppUpdateInfo? info})> _parseManifestPayload(
    Object? rawData, {
    required String platformKey,
    required String currentVersion,
    required int currentBuild,
    List<String>? overrideAndroidAbis,
  }) async {
    final decoded = rawData is Map
        ? rawData
        : jsonDecode(rawData?.toString() ?? '');
    if (decoded is! Map) {
      return (validPayload: false, info: null);
    }
    final sectionRaw = decoded[platformKey];
    if (sectionRaw is! Map) {
      return (validPayload: false, info: null);
    }
    final section = Map<String, dynamic>.from(sectionRaw);

    final latestVersion = (section['version'] as String?)?.trim() ?? '';
    final latestBuild = (section['buildNumber'] as num?)?.toInt() ?? 0;
    final notes = (section['notes'] as String?)?.trim() ?? '';
    if (latestVersion.isEmpty) {
      return (validPayload: false, info: null);
    }

    if (!_isNewer(
      currentVersion: currentVersion,
      currentBuild: currentBuild,
      latestVersion: latestVersion,
      latestBuild: latestBuild,
    )) {
      return (validPayload: true, info: null);
    }

    String? url;
    String? digest;
    bool isOta = false;

    if (platformKey == 'android') {
      final apksRaw = section['apks'];
      if (apksRaw is Map) {
        final pick = await _pickAndroidAsset(
          Map<String, dynamic>.from(apksRaw),
          overrideAbis: overrideAndroidAbis,
        );
        url = pick?.$1;
        digest = pick?.$2;
      }
      url ??= section['url'] as String?;
      digest ??= section['sha256'] as String?;
    } else if (platformKey == 'ios') {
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

    if (url == null || url.isEmpty) {
      return (validPayload: true, info: null);
    }
    if (!isOta) {
      if (!_releaseUrlPattern.hasMatch(url)) {
        return (validPayload: true, info: null);
      }
      if (digest == null || !_sha256Pattern.hasMatch(digest)) {
        return (validPayload: true, info: null);
      }
    }

    final fileName = isOta
        ? null
        : Uri.tryParse(url)?.pathSegments.lastOrNull;

    return (
      validPayload: true,
      info: AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        buildNumber: latestBuild,
        downloadUrl: url,
        sha256: (digest ?? '').toLowerCase(),
        notes: notes,
        fileName: fileName,
        isOtaManifest: isOta,
      ),
    );
  }

  Future<AppUpdateInfo?> _parseGitHubReleasePayload(
    Object? rawData, {
    required String platformKey,
    required String currentVersion,
    required int currentBuild,
    List<String>? overrideAndroidAbis,
  }) async {
    final decoded = rawData is Map
        ? rawData
        : jsonDecode(rawData?.toString() ?? '');
    if (decoded is! Map) return null;
    final tagName = (decoded['tag_name'] as String?)?.trim() ?? '';
    final latestVersion = normalizeVersionAndBuild(
      tagName.replaceFirst(RegExp(r'^v'), ''),
      '0',
    ).version;
    if (latestVersion.isEmpty ||
        !_isNewer(
          currentVersion: currentVersion,
          currentBuild: currentBuild,
          latestVersion: latestVersion,
          latestBuild: 0,
        )) {
      return null;
    }

    final assetsRaw = decoded['assets'];
    if (assetsRaw is! List) return null;
    final assets = <Map<String, dynamic>>[
      for (final a in assetsRaw)
        if (a is Map) Map<String, dynamic>.from(a),
    ];

    final abis = overrideAndroidAbis ??
        (platformKey == 'android' ? await _androidAbis() : const <String>[]);
    Map<String, dynamic>? picked;
    if (platformKey == 'windows') {
      picked = assets
          .where(
            (a) =>
                ((a['name'] as String?)?.toLowerCase().endsWith('.exe') ??
                    false),
          )
          .firstOrNull;
    } else if (platformKey == 'android') {
      for (final abi in abis) {
        final normalizedAbi = abi.toLowerCase();
        final aliases = switch (normalizedAbi) {
          'arm64-v8a' => const ['arm64-v8a', 'arm64'],
          'armeabi-v7a' => const ['armeabi-v7a', 'armv7'],
          _ => <String>[normalizedAbi],
        };
        picked = assets
            .where((a) {
              final name = ((a['name'] as String?) ?? '').toLowerCase();
              return name.endsWith('.apk') &&
                  aliases.any((alias) => name.contains(alias));
            })
            .firstOrNull;
        if (picked != null) break;
      }
      picked ??= assets
          .where((a) {
            final name = ((a['name'] as String?) ?? '').toLowerCase();
            return name.endsWith('.apk') && name.contains('universal');
          })
          .firstOrNull;
    } else if (platformKey == 'ios') {
      picked = assets
          .where(
            (a) =>
                ((a['name'] as String?)?.toLowerCase().endsWith('.ipa') ??
                    false),
          )
          .firstOrNull;
    }
    if (picked == null) return null;

    final url = picked['browser_download_url'] as String?;
    final name = picked['name'] as String?;
    if (url == null || !_releaseUrlPattern.hasMatch(url)) return null;

    var sha = '';
    final rawDigest = (picked['digest'] as String?)?.trim() ?? '';
    if (rawDigest.toLowerCase().startsWith('sha256:')) {
      sha = rawDigest.substring('sha256:'.length).trim();
    }
    if (!_sha256Pattern.hasMatch(sha) && name != null) {
      final body = (decoded['body'] as String?) ?? '';
      final escapedName = RegExp.escape(name);
      final bodyMatch = RegExp(
        '([0-9a-fA-F]{64})\\s+\\*?.*$escapedName|$escapedName[^0-9a-fA-F]*([0-9a-fA-F]{64})',
        caseSensitive: false,
      ).firstMatch(body);
      sha = (bodyMatch?.group(1) ?? bodyMatch?.group(2) ?? '').trim();
    }
    if (!_sha256Pattern.hasMatch(sha)) return null;

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      buildNumber: 0,
      downloadUrl: url,
      sha256: sha.toLowerCase(),
      notes: ((decoded['name'] as String?) ?? '').trim(),
      fileName: name,
    );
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

  Future<List<String>> _androidAbis() async {
    try {
      final android = await DeviceInfoPlugin().androidInfo;
      return android.supportedAbis;
    } catch (_) {
      return const <String>[];
    }
  }

  Future<(String, String)?> _pickAndroidAsset(
    Map<String, dynamic> apks, {
    List<String>? overrideAbis,
  }) async {
    final abis = overrideAbis ?? await _androidAbis();
    for (final abi in abis) {
      final entry = apks[abi];
      if (entry is Map) {
        final url = entry['url'] as String?;
        final sha = entry['sha256'] as String?;
        if (url != null && sha != null) return (url, sha);
      }
    }
    final universal = apks['universal'];
    if (universal is Map) {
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
