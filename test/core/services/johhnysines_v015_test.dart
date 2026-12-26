import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/nuvio/data/nuvio_repository.dart';
import 'package:skystream/core/nuvio/models/nuvio_models.dart';
import 'package:skystream/core/services/instant_playback_service.dart';
import 'package:skystream/features/player/domain/playback_recovery.dart';
import 'package:skystream/features/player/presentation/player_debug_flags.dart';
import 'package:vlc_player/vlc_player.dart';

void main() {
  group('v0.1.5 bundled self-contained streaming sources', () {
    test('assets/nuvio/manifest.json is valid and all scraper JS files exist', () {
      final manifestFile = File('assets/nuvio/manifest.json');
      expect(manifestFile.existsSync(), isTrue);

      final decoded = jsonDecode(manifestFile.readAsStringSync());
      expect(decoded, isA<Map<String, dynamic>>());
      final manifest = NuvioManifest.fromJson(
        Map<String, dynamic>.from(decoded as Map<dynamic, dynamic>),
      );
      expect(manifest.isValid, isTrue);
      expect(manifest.scrapers.length, greaterThanOrEqualTo(10));

      final bundledIds = {for (final s in manifest.scrapers) s.id};
      for (final id in NuvioRepository.kDefaultInstantScraperIds) {
        expect(
          bundledIds,
          contains(id),
          reason: 'Default instant scraper "$id" must be bundled in assets/nuvio',
        );
      }

      for (final scraper in manifest.scrapers) {
        final jsFile = File('assets/nuvio/${scraper.filename}');
        expect(
          jsFile.existsSync(),
          isTrue,
          reason: 'Missing bundled JS asset: assets/nuvio/${scraper.filename}',
        );
        expect(jsFile.lengthSync(), greaterThan(500));
      }
    });

    test('instant stream ranking prioritizes Android-TV-safe 1080p HLS/MP4 over 4K DV MKV and torrents', () {
      const dv4kMkv = StreamResult(
        url: 'https://cdn.test/movie.mkv',
        source: '4K Dolby Vision HDR10 MKV',
        providerName: 'Test',
      );
      const hls1080 = StreamResult(
        url: 'https://cdn.test/master.m3u8',
        source: '1080p · HLS',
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
      final sDv4k = instantStreamPriorityScore(dv4kMkv, preferSafeCodecs: true);
      final sMagnet = instantStreamPriorityScore(magnet, preferSafeCodecs: true);

      expect(sHls, greaterThan(sMp4));
      expect(sMp4, greaterThan(sDv4k));
      expect(sDv4k, greaterThan(sMagnet));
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
