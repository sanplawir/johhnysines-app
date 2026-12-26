import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/providers/device_info_provider.dart';
import 'package:skystream/core/providers/device_memory.dart';
import 'package:skystream/core/services/app_update_service.dart';
import 'package:skystream/core/utils/stream_quality_sorter.dart';
import 'package:skystream/features/player/domain/network_buffer.dart';
import 'package:skystream/features/player/domain/stream_resolver.dart';
import 'package:skystream/features/player/presentation/player_debug_flags.dart';
import 'package:skystream/features/player/presentation/vlc/panel/player_sources_tab.dart';
import 'package:skystream/l10n/generated/app_localizations.dart';
import 'package:vlc_player/vlc_player.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: const <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

void main() {
  group('AppUpdateService', () {
    test('normalizes version+build suffixes consistently', () {
      final norm = AppUpdateService.normalizeVersionAndBuild('0.1.2+3', '0');
      expect(norm.version, '0.1.2');
      expect(norm.build, 3);

      final explicit = AppUpdateService.normalizeVersionAndBuild('v0.1.3', '4');
      expect(explicit.version, 'v0.1.3');
      expect(explicit.build, 4);
    });

    test('falls back from GitHub Pages to raw manifest on failure', () async {
      final digest = 'a' * 64;
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('sanplawir.github.io')) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        if (uri.contains('raw.githubusercontent.com')) {
          return _jsonBody({
            'windows': {
              'version': '0.1.3',
              'buildNumber': 4,
              'url':
                  'https://github.com/sanplawir/johhnysines/releases/download/v0.1.3/JohhnySines-Windows-x64-Setup-0.1.3.exe',
              'sha256': digest,
              'notes': 'v0.1.3 notes',
            },
          });
        }
        throw StateError('Unexpected URI $uri');
      });

      final info = await AppUpdateService.instance.checkForUpdate(
        manual: true,
        client: dio,
        overrideVersion: '0.1.2+3',
        overrideBuildNumber: '0',
        overridePlatformKey: 'windows',
      );
      expect(info, isNotNull);
      expect(info!.latestVersion, '0.1.3');
      expect(info.sha256, digest);
    });

    test('falls back to GitHub Releases API when static manifests fail', () async {
      final digest = 'b' * 64;
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        final uri = options.uri.toString();
        if (uri.contains('sanplawir.github.io') ||
            uri.contains('raw.githubusercontent.com')) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          );
        }
        if (uri.contains('api.github.com/repos/sanplawir/johhnysines/releases/latest')) {
          return _jsonBody({
            'tag_name': 'v0.1.3',
            'name': 'JohhnySines v0.1.3',
            'assets': [
              {
                'name': 'JohhnySines-Android-arm64-v0.1.3.apk',
                'browser_download_url':
                    'https://github.com/sanplawir/johhnysines/releases/download/v0.1.3/JohhnySines-Android-arm64-v0.1.3.apk',
                'digest': 'sha256:$digest',
              },
            ],
          });
        }
        throw StateError('Unexpected URI $uri');
      });

      final info = await AppUpdateService.instance.checkForUpdate(
        manual: true,
        client: dio,
        overrideVersion: '0.1.2',
        overrideBuildNumber: '3',
        overridePlatformKey: 'android',
        overrideAndroidAbis: const ['arm64-v8a'],
      );
      expect(info, isNotNull);
      expect(info!.latestVersion, '0.1.3');
      expect(info.fileName, 'JohhnySines-Android-arm64-v0.1.3.apk');
    });

    test('throws crisp UpdateCheckException on manual offline failure', () async {
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      await expectLater(
        AppUpdateService.instance.checkForUpdate(
          manual: true,
          client: dio,
          overrideVersion: '0.1.3',
          overrideBuildNumber: '4',
          overridePlatformKey: 'windows',
        ),
        throwsA(isA<UpdateCheckException>()),
      );
    });
  });

  group('OnStream resolution deduplication & PlayerSourcesTab', () {
    final streams = <StreamResult>[
      const StreamResult(
        url: 'magnet:?xt=urn:btih:abc',
        source: 'Torrentio · 1080p',
        providerName: 'Torrentio',
      ),
      const StreamResult(
        url: 'https://cdn.example.com/movie-1080p-slow.mp4',
        source: 'Mirror A · 1080p',
        providerName: 'Mirror A',
      ),
      const StreamResult(
        url: 'https://cdn.example.com/movie-1080p-fast.mp4',
        source: 'Mirror B · 1080p',
        providerName: 'Mirror B',
      ),
      const StreamResult(
        url: 'https://cdn.example.com/movie-720p.mp4',
        source: 'Mirror C · 720p',
        providerName: 'Mirror C',
      ),
      const StreamResult(
        url: 'https://cdn.example.com/movie-480p.mp4',
        source: 'Mirror D · 480p',
        providerName: 'Mirror D',
      ),
    ];

    test('deduplicateIndicesByResolution prefers healthy direct over torrent', () {
      final deduped = deduplicateIndicesByResolution(
        streams,
        isHealthy: (i) => i == 2,
      );
      // One per tier (1080p -> index 2 healthy direct, 720p -> index 3, 480p -> index 4).
      expect(deduped, <int>[2, 3, 4]);
    });

    testWidgets('PlayerSourcesTab shows 1 per resolution by default and All pill toggles all', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 480,
              child: PlayerSourcesTab(
                sources: streams,
                currentIndex: 2,
                failed: const <int>{},
                played: const <int>{},
                probes: const <int, ProbeOutcome>{2: ProbeOutcome.healthy},
                onPick: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('All (5)'), findsOneWidget);
      expect(find.text('Mirror B · 1080p'), findsOneWidget);
      expect(find.text('Torrentio · 1080p'), findsNothing);

      await tester.tap(find.text('All (5)'));
      await tester.pumpAndSettle();

      expect(find.text('Torrentio · 1080p'), findsOneWidget);
      expect(find.text('Mirror A · 1080p'), findsOneWidget);
    });
  });

  group('Android TV tier & buffer caps', () {
    test('TVs with <= 2560 MB RAM classify as low tier', () {
      expect(androidTier(physicalRamMb: 2048, lowRam: false, isTv: true), DeviceTier.low);
      expect(androidTier(physicalRamMb: 2048, lowRam: false, isTv: false), DeviceTier.standard);
      expect(androidTier(physicalRamMb: 4096, lowRam: false, isTv: true), DeviceTier.standard);
    });

    test('TV buffer cap limits ring allocation', () {
      final plan = bufferPlanFor(
        media: BufferMedia.httpFile,
        memory: const DeviceMemory(totalMb: 2048, freeMb: 1200),
        fallbackRamMb: 2048,
        metered: false,
        isTv: true,
      );
      expect(plan.ringMb, isNotNull);
      expect(plan.ringMb!, lessThanOrEqualTo(48));
    });

    test('Android keeps platformView renderer for hardware MediaCodec support', () {
      expect(playerAndroidRenderer, VlcAndroidRenderer.platformView);
      expect(VlcPlayerConfig.defaultAndroidRenderer, VlcAndroidRenderer.platformView);
    });
  });
}
