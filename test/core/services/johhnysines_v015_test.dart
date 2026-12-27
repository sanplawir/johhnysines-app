import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/nuvio/data/nuvio_repository.dart';
import 'package:skystream/core/nuvio/models/nuvio_models.dart';
import 'package:skystream/core/services/instant_playback_service.dart';
import 'package:skystream/features/player/domain/playback_recovery.dart';
import 'package:skystream/features/player/domain/source_row_status.dart';
import 'package:skystream/features/player/presentation/player_debug_flags.dart';
import 'package:skystream/features/player/presentation/vlc/player_startup_view.dart';
import 'package:skystream/l10n/generated/app_localizations.dart';
import 'package:vlc_player/vlc_player.dart';

void main() {
  group('v0.1.6 bundled verified direct streaming sources', () {
    test('assets/nuvio/manifest.json is valid and ships the 4 verified direct providers', () {
      final manifestFile = File('assets/nuvio/manifest.json');
      expect(manifestFile.existsSync(), isTrue);

      final decoded = jsonDecode(manifestFile.readAsStringSync());
      expect(decoded, isA<Map<String, dynamic>>());
      final manifest = NuvioManifest.fromJson(
        Map<String, dynamic>.from(decoded as Map<dynamic, dynamic>),
      );
      expect(manifest.isValid, isTrue);
      expect(manifest.scrapers.length, 4);
      expect(
        NuvioRepository.kBuiltInManifestUrl,
        startsWith('asset://'),
      );

      final bundledIds = {for (final s in manifest.scrapers) s.id};
      expect(
        bundledIds,
        equals({'vidrock', 'purstream', 'vidrock_multi', 'dahmer_direct'}),
      );
      expect(bundledIds, equals(NuvioRepository.kDefaultInstantScraperIds));

      for (final scraper in manifest.scrapers) {
        final jsFile = File('assets/nuvio/${scraper.filename}');
        expect(
          jsFile.existsSync(),
          isTrue,
          reason: 'Missing bundled JS asset: assets/nuvio/${scraper.filename}',
        );
        expect(jsFile.lengthSync(), greaterThan(5000));
      }
    });

    test('instant stream ranking prioritizes Original Audio 1080p HLS over regional dubs, 4K DV MKV, and torrents', () {
      const dv4kMkv = StreamResult(
        url: 'https://cdn.test/movie.mkv',
        source: '4K Dolby Vision HDR10 MKV',
        providerName: 'Test',
      );
      const hls1080 = StreamResult(
        url: 'https://cdn.test/master.m3u8',
        source: '1080p · Original Audio · HLS',
        providerName: 'Test',
      );
      const telugu720 = StreamResult(
        url: 'https://cdn.test/Tel_720/index.m3u8',
        source: '720p · Telugu · HLS',
        providerName: 'Test',
      );
      const frenchOnly1080 = StreamResult(
        url: 'https://cdn.test/french.m3u8',
        source: 'Purstream | 1080p | VF',
        providerName: 'Test',
      );
      const mp4_720 = StreamResult(
        url: 'https://cdn.test/movie.mp4',
        source: '720p · MP4',
        providerName: 'Test',
      );
      const magnet = StreamResult(
        url: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
        source: '1080p · Torrent',
        providerName: 'Test',
      );

      final sHls = instantStreamPriorityScore(hls1080, preferSafeCodecs: true);
      final sMp4 = instantStreamPriorityScore(mp4_720, preferSafeCodecs: true);
      final sFr = instantStreamPriorityScore(
        frenchOnly1080,
        preferSafeCodecs: true,
      );
      final sTel = instantStreamPriorityScore(
        telugu720,
        preferSafeCodecs: true,
      );
      final sDv4k = instantStreamPriorityScore(dv4kMkv, preferSafeCodecs: true);
      final sMagnet = instantStreamPriorityScore(magnet, preferSafeCodecs: true);

      expect(sHls, greaterThan(sMp4));
      expect(sHls, greaterThan(sFr));
      expect(sMp4, greaterThan(sTel));
      expect(sMp4, greaterThan(sDv4k));
      expect(sDv4k, greaterThan(sMagnet));
    });
  });

  group('v0.1.6 clean Netflix/OnStream startup view & progress bar', () {
    testWidgets('cleanMode hides raw scraper list and renders live progress bar', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: PlayerStartupView(
              title: 'Dune: Part Two',
              sourceName: 'StreamFlix · 1080p',
              attempt: (index: 1, total: 5),
              rows: const [
                StartupRow(
                  label: 'StreamFlix · 1080p',
                  reachability: SourceReachability.notChecked,
                ),
                StartupRow(
                  label: 'Torrentio · 4K · HDR',
                  reachability: SourceReachability.notChecked,
                ),
              ],
              currentIndex: 0,
              cleanMode: true,
              loadingProgress: 0.78,
              loadingStageLabel: 'Buffering video…',
              onPick: (_) {},
              onBack: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Dune: Part Two'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Buffering video… · 78%'), findsOneWidget);
      expect(find.text('StreamFlix · 1080p'), findsNothing);
      expect(find.text('Torrentio · 4K · HDR'), findsNothing);
      expect(find.text('Source 1 of 5'), findsNothing);
    });
  });

  group('v0.1.5 black-screen detection & renderer guards', () {
    test('shouldRecoverBlackScreen catches advancing audio with zero displayed video frames', () {
      expect(
        shouldRecoverBlackScreen(
          statsAvailable: true,
          hasAudioOrVideoActivity: true,
          measuredFor: const Duration(seconds: 5),
          displayed: 0,
        ),
        isTrue,
      );
      expect(
        shouldRecoverBlackScreen(
          statsAvailable: true,
          hasAudioOrVideoActivity: true,
          measuredFor: const Duration(seconds: 5),
          displayed: 120,
        ),
        isFalse,
      );
      expect(
        shouldRecoverBlackScreen(
          statsAvailable: true,
          hasAudioOrVideoActivity: true,
          measuredFor: const Duration(seconds: 3),
          displayed: 0,
        ),
        isFalse,
      );
      expect(
        shouldRecoverBlackScreen(
          statsAvailable: false,
          hasAudioOrVideoActivity: true,
          measuredFor: const Duration(seconds: 10),
          displayed: 0,
        ),
        isFalse,
      );
    });

    test('playerAndroidRenderer remains PlatformView for MediaCodec hardware video', () {
      expect(playerAndroidRenderer, VlcAndroidRenderer.platformView);
    });
  });
}
