import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:skystream/core/addons/data/addon_client.dart';
import 'package:skystream/core/addons/data/addon_repository.dart';
import 'package:skystream/core/addons/data/addon_stream_service.dart';
import 'package:skystream/core/addons/models/addon_manifest.dart';
import 'package:skystream/core/addons/models/addon_meta.dart'
    show kAddonItemSource;
import 'package:skystream/core/addons/models/addon_stream_source.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/providers/device_memory.dart';
import 'package:skystream/core/services/torrent_service.dart';
import 'package:skystream/features/player/domain/media_options.dart';
import 'package:skystream/features/player/domain/network_buffer.dart';
import 'package:skystream/features/player/presentation/vlc/player_source_chooser_sheet.dart';
import 'package:skystream/features/player/presentation/vlc/player_startup_view.dart';
import 'package:skystream/l10n/generated/app_localizations.dart';

import 'fake_torr_server.dart';

class _FakeAddonRepository extends AddonRepository {
  _FakeAddonRepository(this._addons);
  final List<ManagedAddon> _addons;

  @override
  AddonsState build() => AddonsState(addons: _addons, isLoading: false);

  @override
  Future<void> load() async {}
}

class _FakeAddonStreamService extends AddonStreamService {
  _FakeAddonStreamService(this.streamsByAddon) : super(_DummyAddonClient());

  final Map<String, List<AddonStreamSource>> streamsByAddon;

  @override
  Stream<AddonStreamProgress> resolve({
    required List<ManagedAddon> addons,
    required AddonStreamRequest request,
    bool forceRefresh = false,
    CancelToken? cancelToken,
    bool personWaiting = false,
    Set<String>? only,
  }) async* {
    final providers = AddonStreamService.streamProvidersOf(addons)
        .where((a) => only == null || only.contains(a.id))
        .toList();
    final out = <AddonStreamSource>[
      for (final p in providers) ...?streamsByAddon[p.id],
    ];
    yield AddonStreamProgress(
      streams: out,
      statuses: [
        for (final p in providers)
          AddonQueryStatus(
            addonName: p.displayName,
            outcome: (streamsByAddon[p.id]?.isNotEmpty ?? false)
                ? AddonQueryOutcome.links
                : AddonQueryOutcome.empty,
            linkCount: streamsByAddon[p.id]?.length ?? 0,
          ),
      ],
      completedCount: providers.length,
      totalCount: providers.length,
      isLoading: false,
    );
  }
}

class _DummyAddonClient extends Fake implements AddonClient {}

ManagedAddon _streamAddon(String id, String name) {
  final manifest = AddonManifest.fromJson({
    'id': id,
    'name': name,
    'version': '1.0.0',
    'resources': ['stream'],
    'types': ['movie', 'series'],
  });
  return ManagedAddon(
    manifestUrl: 'https://example.invalid/$id/manifest.json',
    manifest: manifest,
    addedAt: DateTime(2026),
  );
}

void main() {
  group('v0.1.11 PlayerStartupView Choose Source visibility', () {
    testWidgets('shows Choose Source on failure even when rows are empty', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: PlayerStartupView(
              title: 'The Boys',
              failed: true,
              cleanMode: true,
              rows: const [],
              status: 'No streams found.',
              onPick: (_) {},
              onBack: () {},
              onRetry: () {},
              onToggleSourceList: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Choose Source'), findsOneWidget);
      await tester.tap(find.text('Choose Source'));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('shows Choose Source on failure even when cleanMode is false', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: PlayerStartupView(
              title: 'Dune',
              failed: true,
              cleanMode: false,
              rows: const [],
              status: 'Could not play source.',
              onPick: (_) {},
              onBack: () {},
              onRetry: () {},
              onToggleSourceList: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Choose Source'), findsOneWidget);
    });
  });

  group('v0.1.11 AddonStreamRequest builder for player', () {
    test('extracts imdbId and episode coordinates cleanly', () {
      final req = buildAddonStreamRequestForPlayer(
        item: MultimediaItem(
          title: 'The Boys',
          url: 'tt1190634',
          posterUrl: '',
          contentType: MultimediaContentType.series,
          source: kAddonItemSource,
          addonType: 'series',
          year: 2019,
        ),
        videoUrl: 'tt1190634:1:6',
        episode: Episode(
          name: 'The Innocents',
          url: 'tt1190634:1:6',
          season: 1,
          episode: 6,
        ),
      );
      expect(req.type, 'series');
      expect(req.imdbId, 'tt1190634');
      expect(req.season, 1);
      expect(req.episode, 6);
      expect(req.videoId, 'tt1190634:1:6');
    });

    test('uses resolvedImdbId for tmdb-only Explore items', () {
      final req = buildAddonStreamRequestForPlayer(
        item: MultimediaItem(
          title: 'Dune: Part Two',
          url: 'tmdb:693134',
          posterUrl: '',
          contentType: MultimediaContentType.movie,
          source: kAddonItemSource,
          tmdbId: 693134,
          year: 2024,
        ),
        videoUrl: 'tmdb:693134',
        resolvedImdbId: 'tt15239678',
      );
      expect(req.imdbId, 'tt15239678');
      expect(req.contentId, 'tt15239678');
      expect(req.idCandidates, contains('tt15239678'));
    });
  });

  group('v0.1.11 AddonStreamSource codec ranking & tracker fallback', () {
    AddonStreamSource parse(Map<String, dynamic> json) =>
        AddonStreamSource.fromJson(
          json,
          addonId: 'torrentio',
          addonName: 'Torrentio',
        );

    test('penalizes 8K, Dolby Vision, and massive 4K REMUX below playable 1080p', () {
      final eightK = parse(const {
        'name': 'Torrentio\n4320p',
        'title': 'Movie.4320p.AI.Upscale.HEVC 💾 80 GB 👤 25',
        'infoHash': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      });
      final dolbyVision = parse(const {
        'name': 'Torrentio\n4k DV | HDR',
        'title': 'Movie.2160p.DV.HDR10.REMUX.HEVC 💾 65 GB 👤 200',
        'infoHash': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      });
      final safe1080 = parse(const {
        'name': 'Torrentio\n1080p',
        'title': 'Movie.1080p.WEB-DL.x264 💾 3.2 GB 👤 120',
        'infoHash': 'cccccccccccccccccccccccccccccccccccccccc',
      });

      expect(eightK.isEightK, isTrue);
      expect(eightK.qualityLabel, '8K');
      expect(dolbyVision.isDolbyVision, isTrue);
      expect(dolbyVision.isRemux, isTrue);
      expect(safe1080.score, greaterThan(eightK.score));
      expect(safe1080.score, greaterThan(dolbyVision.score));
    });

    test('appends fallback trackers when add-on returns trackerless infoHash', () {
      final torrentio = parse(const {
        'name': 'Torrentio\n1080p',
        'infoHash': '08ada5a7a6183aae1e09d831df6748d566095a10',
      });
      final magnet = torrentio.magnetUri!;
      expect(magnet, contains('magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10'));
      expect(magnet, contains('&tr='));
      expect(magnet, contains('opentrackr.org'));
    });
  });

  group('v0.1.11 TorrentService non-video file protection & trackers', () {
    test('skips poster/non-video file even when so= points to index 0', () async {
      final fake = FakeTorrServer();
      final service = TorrentService.forTesting(fake);
      // In FakeTorrServer, file 0 is poster.jpg and file 1 is Sintel.mkv.
      final url = await http.runWithClient(
        () => service.getStreamUrl(
          'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10&so=0',
        ),
        () => fake.client,
      );
      expect(url, isNotNull);
      expect(url, endsWith('&index=1&play'));
    });
  });

  group('v0.1.11 playbackMediaOptions black-screen decoder flags', () {
    BufferPlan samplePlan() => bufferPlanFor(
      media: BufferMedia.torrent,
      memory: const DeviceMemory(totalMb: 8192, freeMb: 4096),
      fallbackRamMb: 4096,
      metered: false,
      label: '1080p',
      maxHeight: 1080,
    );

    test('softwareDecode disables Android MediaCodec direct rendering', () {
      final opts = playbackMediaOptions(
        live: false,
        plan: samplePlan(),
        softwareDecode: true,
        languageOption: ':audio-language=en',
      );
      expect(opts, containsAll([
        ':avcodec-hw=none',
        ':no-mediacodec-dr',
        ':no-omxil-dr',
        ':codec=all',
      ]));
      expect(opts.last, ':audio-language=en');
    });

    test('preventLateFrameDrop and compatDecode emit frame-preservation options', () {
      final proactive = playbackMediaOptions(
        live: false,
        plan: samplePlan(),
        preventLateFrameDrop: true,
      );
      expect(proactive, containsAll([
        ':no-drop-late-frames',
        ':avcodec-skiploopfilter=1',
      ]));

      final compat = playbackMediaOptions(
        live: false,
        plan: samplePlan(),
        compatDecode: true,
        languageOption: ':audio-language=en',
      );
      expect(compat, containsAll([
        ':no-drop-late-frames',
        ':no-skip-frames',
        ':avcodec-skiploopfilter=2',
        ':avcodec-fast',
      ]));
      expect(compat.last, ':audio-language=en');
    });
  });

  group('v0.1.11 PlayerSourceChooserSheet multi-addon selection', () {
    testWidgets('shows Direct plus installed add-ons (Torrentio, CineStream) and filters cleanly', (
      tester,
    ) async {
      final torrentio = _streamAddon('com.stremio.torrentio', 'Torrentio');
      final cinestream = _streamAddon('com.stremio.cinestream', 'CineStream');
      final fakeStreamService = _FakeAddonStreamService({
        torrentio.id: [
          const AddonStreamSource(
            addonId: 'com.stremio.torrentio',
            addonName: 'Torrentio',
            name: 'Torrentio\n1080p',
            title: 'The.Boys.S01E06.1080p.WEB-DL 💾 2.1 GB 👤 88',
            infoHash: '1111111111111111111111111111111111111111',
          ),
        ],
        cinestream.id: [
          const AddonStreamSource(
            addonId: 'com.stremio.cinestream',
            addonName: 'CineStream',
            name: 'CineStream 1080p',
            title: 'Direct MP4',
            url: 'https://cdn.example/boys-s01e06.mp4',
          ),
        ],
      });

      PlayerSourceChoice? picked;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            addonRepositoryProvider.overrideWith(
              () => _FakeAddonRepository([torrentio, cinestream]),
            ),
            addonStreamServiceProvider.overrideWithValue(fakeStreamService),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      picked = await PlayerSourceChooserSheet.open(
                        context,
                        item: MultimediaItem(
                          title: 'The Boys',
                          url: 'tt1190634',
                          posterUrl: '',
                          contentType: MultimediaContentType.series,
                          source: kAddonItemSource,
                          addonType: 'series',
                          imdbId: 'tt1190634',
                        ),
                        videoUrl: 'tt1190634:1:6',
                        episode: Episode(
                          name: 'The Innocents',
                          url: 'tt1190634:1:6',
                          season: 1,
                          episode: 6,
                        ),
                        directStreams: const [
                          StreamResult(
                            url: 'https://direct.example/1080.m3u8',
                            source: 'Direct · 1080p',
                          ),
                        ],
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Shows Direct, All Add-ons, Torrentio, and CineStream chips.
      expect(find.widgetWithText(FilterChip, 'Direct (1)'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'All Add-ons'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'Torrentio'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'CineStream'), findsOneWidget);

      // Filter down to CineStream only and select its stream.
      await tester.tap(find.widgetWithText(FilterChip, 'CineStream'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Direct MP4'), findsOneWidget);

      await tester.tap(find.textContaining('Direct MP4'));
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked!.isBuiltInDirect, isFalse);
      expect(picked!.streams.first.url, 'https://cdn.example/boys-s01e06.mp4');
    });
  });
}
