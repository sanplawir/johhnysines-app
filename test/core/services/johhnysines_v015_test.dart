import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/nuvio/data/nuvio_repository.dart';
import 'package:skystream/core/nuvio/models/nuvio_models.dart';
import 'package:skystream/core/services/instant_playback_service.dart';
import 'package:skystream/features/player/domain/hls_quality.dart';
import 'package:skystream/features/player/domain/playback_recovery.dart';
import 'package:skystream/features/player/domain/source_row_status.dart';
import 'package:skystream/features/player/domain/subtitle_duration_matcher.dart';
import 'package:skystream/features/player/domain/subtitle_search_target.dart';
import 'package:skystream/features/player/presentation/player_debug_flags.dart';
import 'package:skystream/features/player/presentation/vlc/panel/player_panel.dart';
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

  group('v0.1.7 resolution-only Quality tab & multi-resolution ladder', () {
    test('combinedQualityLadder merges HLS variants, direct stream resolutions, and video height', () {
      const streams = <StreamResult>[
        StreamResult(
          url: 'https://cdn.test/4k.mkv',
          source: 'Direct · 2160p',
          providerName: 'Direct',
        ),
        StreamResult(
          url: 'https://cdn.test/1080.m3u8',
          source: 'Direct · 1080p',
          providerName: 'Direct',
        ),
        StreamResult(
          url: 'https://cdn.test/480.m3u8',
          source: 'Direct · 480p',
          providerName: 'Direct',
        ),
      ];
      final ladder = combinedQualityLadder(
        hlsLadder: const [720, 360],
        streams: streams,
        activeVideoHeight: 1088,
      );
      expect(ladder, equals([2160, 1080, 720, 480, 360]));
      expect(bestStreamIndexForHeight(streams, 2160), 0);
      expect(bestStreamIndexForHeight(streams, 1080), 1);
      expect(bestStreamIndexForHeight(streams, 480), 2);
      expect(bestStreamIndexForHeight(streams, 360), isNull);
    });

    test('availablePanelTabs hides Sources and exposes Quality in resolutionOnlyMode', () {
      final tabs = availablePanelTabs(
        sourceCount: 5,
        episodeCount: 1,
        fileCount: 0,
        qualityCount: 1,
        resolutionOnlyMode: true,
      );
      expect(tabs, contains(PlayerPanelTab.quality));
      expect(tabs, isNot(contains(PlayerPanelTab.sources)));
      expect(tabs, contains(PlayerPanelTab.audio));
      expect(tabs, contains(PlayerPanelTab.subtitles));
    });
  });

  group('v0.1.7 duration-matched subtitle filtering', () {
    test('extractSubtitleLastTimestamp parses SRT, WebVTT, and ASS end timestamps', () {
      const srt = '''
1
00:00:05,000 --> 00:00:08,500
Hello world.

900
02:38:12,250 --> 02:38:16,500
The end.
''';
      expect(
        extractSubtitleLastTimestamp(srt),
        const Duration(hours: 2, minutes: 38, seconds: 16, milliseconds: 500),
      );

      const vtt = '''
WEBVTT

00:41:10.100 --> 00:41:14.750
Final line.
''';
      expect(
        extractSubtitleLastTimestamp(vtt),
        const Duration(minutes: 41, seconds: 14, milliseconds: 750),
      );

      const ass =
          'Dialogue: 0,0:44:10.00,0:44:15.50,Default,,0,0,0,,Goodbye!';
      expect(
        extractSubtitleLastTimestamp(ass),
        const Duration(minutes: 44, seconds: 15, milliseconds: 500),
      );
    });

    test('subtitleMatchesVideoDuration accepts silent end credits and rejects wrong cuts/FPS', () {
      const dune = Duration(hours: 2, minutes: 46); // 166 min
      // Ends 8 min before credits finish -> valid match.
      expect(
        subtitleMatchesVideoDuration(
          videoDuration: dune,
          subtitleDuration: const Duration(hours: 2, minutes: 38),
        ),
        isTrue,
      );
      // Runs 5 minutes past end of video -> wrong cut/FPS -> rejected.
      expect(
        subtitleMatchesVideoDuration(
          videoDuration: dune,
          subtitleDuration: const Duration(hours: 2, minutes: 51),
        ),
        isFalse,
      );
      // Ends 40 minutes early -> truncated / wrong cut -> rejected.
      expect(
        subtitleMatchesVideoDuration(
          videoDuration: dune,
          subtitleDuration: const Duration(hours: 2, minutes: 6),
        ),
        isFalse,
      );
    });

    test('SubtitleSearchTarget extracts IMDb id from Cinemeta item.url', () {
      final item = MultimediaItem(
        title: 'Dune: Part Two',
        url: 'tt15239678',
        posterUrl: '',
        contentType: MultimediaContentType.movie,
      );
      final target = SubtitleSearchTarget.of(item, null);
      expect(target.imdbId, 'tt15239678');
    });
  });
}
