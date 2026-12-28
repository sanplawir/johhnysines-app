import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/player/domain/stream_resolver.dart' show ProviderReader;
import '../addons/data/addon_client.dart';
import '../addons/data/addon_playback_launcher.dart';
import '../addons/data/addon_repository.dart';
import '../addons/data/addon_stream_service.dart';
import '../addons/data/builtin_addons.dart';
import '../addons/models/addon_meta.dart';
import '../domain/entity/multimedia_item.dart';
import '../models/tmdb_details.dart';
import '../nuvio/data/nuvio_repository.dart';
import '../nuvio/data/nuvio_stream_service.dart';
import '../nuvio/data/nuvio_tmdb.dart';
import '../router/app_router.dart';

/// Optional community Stremio add-on presets shown as secondary sources in
/// Add-ons management (never required for 1-click built-in playback).
const String kOptionalTorrentioManifestUrl =
    'https://torrentio.strem.fun/manifest.json';

/// Loads built-in instant Home catalog rows from Cinemeta so JohhnySines is
/// watchable on first launch with zero manual extension/repo setup.
Future<Map<String, List<MultimediaItem>>> fetchBuiltInInstantCatalog(
  Ref ref,
) async {
  // Warm built-in Nuvio direct scrapers in the background without blocking UI.
  unawaited(ref.read(nuvioRepositoryProvider.notifier).ensureBuiltInSeeded());

  final client = ref.read(addonClientProvider);
  final cinemeta = BuiltInAddons.cinemeta;

  final results = await Future.wait(<Future<List<AddonMetaPreview>>>[
    client
        .catalog(cinemeta, type: 'movie', id: 'top')
        .catchError((Object _) => const <AddonMetaPreview>[]),
    client
        .catalog(cinemeta, type: 'series', id: 'top')
        .catchError((Object _) => const <AddonMetaPreview>[]),
  ]);

  final movies = results[0]
      .take(40)
      .map((p) => p.toMultimediaItem(addonUrl: BuiltInAddons.cinemetaUrl))
      .toList(growable: false);
  final series = results[1]
      .take(40)
      .map((p) => p.toMultimediaItem(addonUrl: BuiltInAddons.cinemetaUrl))
      .toList(growable: false);
  final topRated = movies
      .where((m) => (m.score ?? 0) >= 7.2)
      .take(25)
      .toList(growable: false);

  final sections = <String, List<MultimediaItem>>{};
  if (movies.isNotEmpty) sections['Trending Movies'] = movies;
  if (series.isNotEmpty) sections['Popular Series'] = series;
  if (topRated.length >= 5) sections['Top Rated Movies'] = topRated;
  return sections;
}

/// Rich built-in Explore catalog sourced from Cinemeta so the Explore page
/// works immediately after install with no TMDB API key or manual add-ons.
Future<Map<String, List<MultimediaItem>>> fetchBuiltInExploreCatalog(
  Ref ref,
) async {
  unawaited(ref.read(nuvioRepositoryProvider.notifier).ensureBuiltInSeeded());

  final client = ref.read(addonClientProvider);
  final cinemeta = BuiltInAddons.cinemeta;
  const genres = <String>['Action', 'Comedy', 'Sci-Fi', 'Thriller', 'Horror', 'Drama'];

  final baseFutures = <Future<List<AddonMetaPreview>>>[
    client
        .catalog(cinemeta, type: 'movie', id: 'top')
        .catchError((Object _) => const <AddonMetaPreview>[]),
    client
        .catalog(cinemeta, type: 'series', id: 'top')
        .catchError((Object _) => const <AddonMetaPreview>[]),
    for (final genre in genres)
      client
          .catalog(cinemeta, type: 'movie', id: 'top', extra: {'genre': genre})
          .catchError((Object _) => const <AddonMetaPreview>[]),
  ];
  final results = await Future.wait(baseFutures);
  final sections = <String, List<MultimediaItem>>{};

  List<MultimediaItem> convert(List<AddonMetaPreview> list) => list
      .take(30)
      .map((p) => p.toMultimediaItem(addonUrl: BuiltInAddons.cinemetaUrl))
      .toList(growable: false);

  final popularMovies = convert(results[0]);
  final popularSeries = convert(results[1]);
  if (popularMovies.isNotEmpty) sections['Trending Movies'] = popularMovies;
  if (popularSeries.isNotEmpty) sections['Popular Series'] = popularSeries;

  for (var i = 0; i < genres.length; i++) {
    final items = convert(results[i + 2]);
    if (items.isNotEmpty) sections['${genres[i]} Movies'] = items;
  }
  return sections;
}

/// Launches true 1-click built-in playback directly from an Explore/TMDB
/// details page (for either a movie or a specific TV episode).
void openTmdbInstantPlay(
  BuildContext context,
  TmdbDetails data, {
  Episode? episode,
  List<Episode>? episodes,
}) {
  final isSeries = episode != null || data.tmdbMediaType == 'tv';
  final numericTmdbId = data.tmdbId ?? (data.id > 0 ? data.id : null);
  final baseId = (data.imdbId != null && data.imdbId!.startsWith('tt'))
      ? data.imdbId!
      : 'tmdb:${numericTmdbId ?? data.id}';
  final effectiveEpisode =
      episode ??
      (isSeries
          ? Episode(
              name: 'Episode 1',
              url: '$baseId:1:1',
              season: 1,
              episode: 1,
            )
          : null);
  final videoUrl = effectiveEpisode != null
      ? (effectiveEpisode.url.isNotEmpty
            ? effectiveEpisode.url
            : '$baseId:${effectiveEpisode.season}:${effectiveEpisode.episode}')
      : baseId;

  final item = MultimediaItem(
    title: data.title,
    url: baseId,
    posterUrl: data.posterUrl,
    bannerUrl: data.backdropImageUrl,
    description: data.overview,
    contentType: isSeries
        ? MultimediaContentType.series
        : MultimediaContentType.movie,
    source: kAddonItemSource,
    addonUrl: BuiltInAddons.cinemetaUrl,
    addonType: isSeries ? 'series' : 'movie',
    tmdbId: numericTmdbId,
    imdbId: data.imdbId,
    year: data.year,
    episodes: episodes,
  );

  PlayerRoute(
    $extra: PlayerRouteExtra(
      item: item,
      videoUrl: videoUrl,
      episode: effectiveEpisode,
    ),
  ).push<void>(context);
}

/// Primary navigation helper: always opens the preview/details page first so
/// viewers can see the synopsis, rating, cast, and trailer before pressing
/// Play (which launches instant 1-click playback with no source searching).
void openItemPrimaryAction(BuildContext context, MultimediaItem item) {
  openItemDetails(context, item);
}

/// Secondary details navigation helper (e.g. long-press on a movie poster when
/// the viewer wants overview, trailers, cast, or manual add-on/Torrentio lists).
void openItemDetails(BuildContext context, MultimediaItem item) {
  if (item.source == kAddonItemSource) {
    AddonDetailRoute(
      type:
          item.addonType ??
          (item.contentType == MultimediaContentType.movie
              ? 'movie'
              : 'series'),
      id: item.url,
      addonUrl: item.addonUrl ?? BuiltInAddons.cinemetaUrl,
    ).push<void>(context);
    return;
  }
  DetailsRoute($extra: DetailsRouteExtra(item: item)).push<void>(context);
}

bool _isTorrentResult(StreamResult s) {
  final lower = s.url.trim().toLowerCase();
  return lower.startsWith('magnet:') ||
      lower.contains('infohash=') ||
      s.source.toLowerCase().contains('torrent');
}

/// Ranks direct HTTP/HLS/MP4 streams so Android TV and low-power boxes pick
/// reliable hardware-decodable streams first (1080p/720p H.264/HLS/MP4 without
/// Dolby Vision/HDR10) instead of heavy 4K DV MKV files that often black-screen.
int instantStreamPriorityScore(StreamResult s, {bool preferSafeCodecs = false}) {
  final lowerUrl = s.url.toLowerCase();
  final lowerLabel = s.source.toLowerCase();
  var score = 0;

  if (!_isTorrentResult(s)) {
    score += 1000;
  }
  if (lowerUrl.contains('.m3u8')) {
    score += 220;
  } else if (lowerUrl.contains('.mp4')) {
    score += 180;
  } else if (lowerUrl.contains('.mkv')) {
    score += 60;
  }

  final isDvOrHdr = RegExp(
    r'\b(dolby\s*vision|dovi|dv|hdr10\+?|hdr)\b',
    caseSensitive: false,
  ).hasMatch('$lowerLabel $lowerUrl');
  final isRegionalDub = RegExp(
    r'(tel_|tam_|hin_|mal_|\btelugu\b|\btamil\b|\bhindi\b|\bmalayalam\b|\bkannada\b|\bbengali\b|french-only)',
    caseSensitive: false,
  ).hasMatch('$lowerLabel $lowerUrl');
  final isFrenchOnly =
      RegExp(r'\bvf\b', caseSensitive: false).hasMatch(lowerLabel) &&
      !RegExp(
        r'(dual|vostfr|original|english|\ben\b)',
        caseSensitive: false,
      ).hasMatch(lowerLabel);
  final isOriginalOrDual = RegExp(
    r'(original\s*audio|dual-audio|\benglish\b)',
    caseSensitive: false,
  ).hasMatch(lowerLabel);
  final is4k = RegExp(
    r'\b(4k|2160p?|uhd)\b',
    caseSensitive: false,
  ).hasMatch('$lowerLabel $lowerUrl');
  final is1080 = RegExp(
    r'\b(1080p?|fhd)\b',
    caseSensitive: false,
  ).hasMatch('$lowerLabel $lowerUrl');
  final is720 = RegExp(
    r'\b(720p?|hd)\b',
    caseSensitive: false,
  ).hasMatch('$lowerLabel $lowerUrl');

  if (isRegionalDub) score -= 350;
  if (isFrenchOnly) score -= 220;
  if (isOriginalOrDual) score += 40;

  if (preferSafeCodecs) {
    if (is1080) {
      score += 160;
    } else if (is720) {
      score += 130;
    } else if (is4k) {
      score -= 80;
    }
    if (isDvOrHdr) score -= 180;
  } else {
    if (is1080) {
      score += 150;
    } else if (is4k) {
      score += 120;
    } else if (is720) {
      score += 100;
    }
  }
  return score;
}

List<StreamResult> _rankInstantStreams(
  List<StreamResult> direct,
  List<StreamResult> torrents,
) {
  final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final sortedDirect = List<StreamResult>.of(direct)
    ..sort(
      (a, b) => instantStreamPriorityScore(b, preferSafeCodecs: isAndroid)
          .compareTo(
            instantStreamPriorityScore(a, preferSafeCodecs: isAndroid),
          ),
    );
  // TorrServer is stripped from Android APKs, so keep magnet links strictly
  // after direct HTTP links (and drop them only when healthy direct streams
  // are already present).
  if (isAndroid && sortedDirect.isNotEmpty) {
    return sortedDirect;
  }
  return <StreamResult>[...sortedDirect, ...torrents];
}

/// Resolves playable streams for zero-setup 1-click titles by running ONLY the
/// bundled, verified direct-HTTP providers first (never mixing Torrentio or
/// third-party add-ons into default 1-click playback). Each arriving direct
/// stream can be immediately verified with [probeReachable] so dead 404/429/HTML
/// links are dropped before playback begins.
///
/// Only if the built-in direct providers return zero playable streams does it
/// fall back to enabled Stremio stream add-ons.
Future<List<StreamResult>> resolveInstantPlaybackStreams({
  required ProviderReader read,
  required MultimediaItem item,
  required String videoUrl,
  void Function(List<StreamResult> streams)? onCandidates,
  void Function(double progress, String label)? onProgress,
  Future<bool> Function(StreamResult stream)? probeReachable,
  bool Function()? isCancelled,
}) async {
  onProgress?.call(0.15, 'Connecting to stream…');
  // Ensure built-in direct providers are seeded if user taps Play immediately
  // on cold first install.
  try {
    await read(nuvioRepositoryProvider.notifier)
        .ensureBuiltInSeeded()
        .timeout(const Duration(seconds: 6));
  } catch (_) {
    // Proceed with whatever providers/add-ons are currently loaded.
  }
  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  final isMovie = item.contentType == MultimediaContentType.movie;
  final episode = item.episodes?.firstWhereOrNull((e) => e.url == videoUrl);
  final (parsedSeason, parsedEpisode) = _parseEpisodeFromVideoUrl(videoUrl);
  final season = episode?.season ?? parsedSeason;
  final episodeNum = episode?.episode ?? parsedEpisode;

  final imdbId =
      item.imdbId ??
      (item.url.startsWith('tt') ? item.url.split(':').first : null);
  var tmdbId = item.tmdbId != null && item.tmdbId! > 0
      ? '${item.tmdbId}'
      : (item.url.startsWith('tmdb:')
            ? item.url.substring(5).split(':').first
            : null);
  if (tmdbId == null && imdbId != null) {
    try {
      tmdbId = await read(nuvioTmdbServiceProvider)
          .tmdbIdForImdbId(imdbId, type: isMovie ? 'movie' : 'tv')
          .timeout(const Duration(seconds: 7));
    } catch (_) {
      // Proceed with IMDb ID if TMDB/Cinemeta lookup fails or times out.
    }
  }
  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  final nuvioTargetId = tmdbId ?? imdbId ?? item.url;
  final nuvioService = read<NuvioStreamService>(nuvioStreamServiceProvider);

  final verifiedDirect = <StreamResult>[];
  final unverifiedDirect = <StreamResult>[];
  final failedProbeUrls = <String>{};
  final torrentLinks = <StreamResult>[];
  final seenUrls = <String>{};
  final pendingProbes = <Future<void>>[];

  final firstVerified = Completer<void>();
  final nuvioDone = Completer<void>();
  var announcedVerifying = false;

  void emitVerified() {
    onCandidates?.call(_rankInstantStreams(verifiedDirect, torrentLinks));
  }

  void handleIncoming(Iterable<StreamResult> incoming) {
    for (final s in incoming) {
      final key = s.url.trim();
      if (key.isEmpty || !seenUrls.add(key)) continue;
      if (_isTorrentResult(s)) {
        torrentLinks.add(s);
        continue;
      }
      unverifiedDirect.add(s);
      if (probeReachable == null) {
        verifiedDirect.add(s);
        emitVerified();
        if (!firstVerified.isCompleted) {
          onProgress?.call(0.65, 'Starting playback…');
          firstVerified.complete();
        }
        continue;
      }
      if (!announcedVerifying) {
        announcedVerifying = true;
        onProgress?.call(0.45, 'Verifying playback…');
      }
      final probeFuture = probeReachable(s)
          .catchError((Object _) => false)
          .then((ok) {
            if (isCancelled?.call() ?? false) return;
            if (!ok) {
              failedProbeUrls.add(key);
              return;
            }
            verifiedDirect.add(s);
            emitVerified();
            if (!firstVerified.isCompleted) {
              onProgress?.call(0.65, 'Starting playback…');
              firstVerified.complete();
            }
          });
      pendingProbes.add(probeFuture);
    }
  }

  // Step A: ONLY run built-in verified direct-HTTP providers first.
  StreamSubscription<NuvioProgress>? nuvioSub;
  nuvioSub = nuvioService
      .resolve(
        tmdbId: nuvioTargetId,
        mediaType: isMovie ? 'movie' : 'tv',
        season: isMovie ? null : season,
        episode: isMovie ? null : episodeNum,
        personWaiting: true,
        only: NuvioRepository.kDefaultInstantScraperIds,
      )
      .listen(
        (progress) {
          if (isCancelled?.call() ?? false) return;
          if (progress.streams.isNotEmpty) {
            handleIncoming([
              for (final n in progress.streams)
                if (!n.isTorrent) n.toStreamResult(),
            ]);
          }
          if (!progress.isLoading && !nuvioDone.isCompleted) {
            nuvioDone.complete();
          }
        },
        onError: (_) {
          if (!nuvioDone.isCompleted) nuvioDone.complete();
        },
        onDone: () {
          if (!nuvioDone.isCompleted) nuvioDone.complete();
        },
      );

  try {
    // Allow up to 14s for slower built-in direct providers (e.g. cold isolate
    // startup or 7–12s HLS providers) while still returning 450ms after the
    // first verified stream lands so fast titles start immediately.
    await Future.any(<Future<void>>[
      nuvioDone.future.then(
        (_) => Future.wait(List<Future<void>>.of(pendingProbes)),
      ),
      firstVerified.future.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 450)),
      ),
      Future<void>.delayed(const Duration(milliseconds: 14000)),
    ]);
    // If streams arrived right before the timeout and probes are still
    // settling, give them a brief grace window instead of discarding them.
    if (verifiedDirect.isEmpty &&
        pendingProbes.isNotEmpty &&
        !(isCancelled?.call() ?? false)) {
      await Future.any(<Future<void>>[
        firstVerified.future,
        Future.wait(List<Future<void>>.of(pendingProbes)),
        Future<void>.delayed(const Duration(milliseconds: 2500)),
      ]);
    }
  } finally {
    await nuvioSub.cancel();
  }

  if (verifiedDirect.isNotEmpty) {
    final ranked = _rankInstantStreams(verifiedDirect, const <StreamResult>[]);
    onCandidates?.call(ranked);
    return ranked;
  }

  // Never discard direct streams that arrived from our built-in providers just
  // because an HTTP range/HEAD probe was still in flight when the timeout hit.
  final unsettledDirect = unverifiedDirect
      .where((s) => !failedProbeUrls.contains(s.url.trim()))
      .toList();
  if (unsettledDirect.isNotEmpty && !(isCancelled?.call() ?? false)) {
    final ranked = _rankInstantStreams(unsettledDirect, const <StreamResult>[]);
    onCandidates?.call(ranked);
    return ranked;
  }

  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  // Step B: ONLY when built-in direct providers returned zero reachable
  // streams, fall back to enabled Stremio add-ons.
  final addonRepoState = read(addonRepositoryProvider);
  final streamAddons = AddonStreamService.streamProvidersOf(
    addonRepoState.enabled,
  );
  if (streamAddons.isEmpty) {
    if (unverifiedDirect.isNotEmpty) {
      final ranked = _rankInstantStreams(
        unverifiedDirect,
        const <StreamResult>[],
      );
      onCandidates?.call(ranked);
      return ranked;
    }
    return const <StreamResult>[];
  }

  onProgress?.call(0.40, 'Checking installed add-ons…');
  var effectiveImdbId = imdbId;
  if (effectiveImdbId == null && item.title.trim().isNotEmpty) {
    try {
      effectiveImdbId = await read(addonClientProvider)
          .resolveImdbId(
            title: item.title,
            type: isMovie ? 'movie' : 'series',
            year: item.year,
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      // Best-effort IMDb resolution for tmdb:-only titles.
    }
  }
  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  final addonStreamService =
      read<AddonStreamService>(addonStreamServiceProvider);
  final converter =
      read<AddonStreamConverter>(addonStreamConverterProvider);

  final addonFirstDirect = Completer<void>();
  final addonDone = Completer<void>();
  final addonDirect = <StreamResult>[];
  final addonTorrents = <StreamResult>[];
  final addonSeen = <String>{};

  final effectiveVideoId = episode == null
      ? null
      : (videoUrl.startsWith('tmdb:') &&
                effectiveImdbId != null &&
                season != null &&
                episodeNum != null
            ? '$effectiveImdbId:$season:$episodeNum'
            : videoUrl);

  final req = AddonStreamRequest(
    type: item.addonType ?? (isMovie ? 'movie' : 'series'),
    contentId: (item.url.startsWith('tmdb:') && effectiveImdbId != null)
        ? effectiveImdbId
        : item.url,
    videoId: effectiveVideoId,
    season: season,
    episode: episodeNum,
    imdbId: effectiveImdbId,
    tmdbId: int.tryParse(tmdbId ?? '') ?? item.tmdbId,
    title: item.title,
    year: item.year,
  );

  final addonSub = addonStreamService
      .resolve(
        addons: streamAddons,
        request: req,
        personWaiting: true,
      )
      .listen(
        (AddonStreamProgress progress) {
          if (isCancelled?.call() ?? false) return;
          if (progress.streams.isNotEmpty) {
            var added = false;
            for (final s in converter.toStreamResults(progress.streams)) {
              final key = s.url.trim();
              if (key.isEmpty || !addonSeen.add(key)) continue;
              if (_isTorrentResult(s)) {
                addonTorrents.add(s);
              } else {
                addonDirect.add(s);
              }
              added = true;
            }
            if (added) {
              onCandidates?.call(_rankInstantStreams(addonDirect, addonTorrents));
            }
            if (addonDirect.isNotEmpty && !addonFirstDirect.isCompleted) {
              onProgress?.call(0.65, 'Starting playback…');
              addonFirstDirect.complete();
            }
          }
          if (!progress.isLoading && !addonDone.isCompleted) {
            addonDone.complete();
          }
        },
        onError: (_) {
          if (!addonDone.isCompleted) addonDone.complete();
        },
        onDone: () {
          if (!addonDone.isCompleted) addonDone.complete();
        },
      );

  try {
    await Future.any(<Future<void>>[
      addonDone.future,
      addonFirstDirect.future.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 450)),
      ),
      Future<void>.delayed(const Duration(milliseconds: 6500)),
    ]);
  } finally {
    await addonSub.cancel();
  }

  final addonRanked = _rankInstantStreams(addonDirect, addonTorrents);
  if (addonRanked.isNotEmpty) return addonRanked;
  if (unverifiedDirect.isNotEmpty) {
    final ranked = _rankInstantStreams(
      unverifiedDirect,
      const <StreamResult>[],
    );
    onCandidates?.call(ranked);
    return ranked;
  }
  return const <StreamResult>[];
}

/// Runs quietly in the background after initial 1-click playback starts so
/// slower built-in direct providers (e.g. 4K, 720p, 480p mirrors) can finish
/// and populate the player's resolution-only Quality tab without delaying
/// playback startup.
Future<List<StreamResult>> enrichInstantResolutionStreams({
  required ProviderReader read,
  required MultimediaItem item,
  required String videoUrl,
  required Set<String> existingUrls,
  required Future<bool> Function(StreamResult stream) probeReachable,
  bool Function()? isCancelled,
}) async {
  if (isCancelled?.call() ?? false) return const <StreamResult>[];
  final isMovie = item.contentType == MultimediaContentType.movie;
  final episode = item.episodes?.firstWhereOrNull((e) => e.url == videoUrl);
  final (parsedSeason, parsedEpisode) = _parseEpisodeFromVideoUrl(videoUrl);
  final season = episode?.season ?? parsedSeason;
  final episodeNum = episode?.episode ?? parsedEpisode;

  final imdbId =
      item.imdbId ??
      (item.url.startsWith('tt') ? item.url.split(':').first : null);
  var tmdbId = item.tmdbId != null && item.tmdbId! > 0
      ? '${item.tmdbId}'
      : (item.url.startsWith('tmdb:')
            ? item.url.substring(5).split(':').first
            : null);
  if (tmdbId == null && imdbId != null) {
    try {
      tmdbId = await read(nuvioTmdbServiceProvider)
          .tmdbIdForImdbId(imdbId, type: isMovie ? 'movie' : 'tv')
          .timeout(const Duration(seconds: 7));
    } catch (_) {
      // Proceed with IMDb ID if TMDB/Cinemeta lookup fails.
    }
  }
  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  final nuvioTargetId = tmdbId ?? imdbId ?? item.url;
  final nuvioService = read<NuvioStreamService>(nuvioStreamServiceProvider);

  final seen = <String>{...existingUrls};
  final discovered = <StreamResult>[];
  final pendingProbes = <Future<void>>[];
  final done = Completer<void>();

  final sub = nuvioService
      .resolve(
        tmdbId: nuvioTargetId,
        mediaType: isMovie ? 'movie' : 'tv',
        season: isMovie ? null : season,
        episode: isMovie ? null : episodeNum,
        personWaiting: false,
        only: NuvioRepository.kDefaultInstantScraperIds,
      )
      .listen(
        (progress) {
          if (isCancelled?.call() ?? false) return;
          for (final n in progress.streams) {
            if (n.isTorrent) continue;
            final s = n.toStreamResult();
            final key = s.url.trim();
            if (key.isEmpty || !seen.add(key)) continue;
            pendingProbes.add(
              probeReachable(s)
                  .catchError((Object _) => false)
                  .then((ok) {
                    if (ok && !(isCancelled?.call() ?? false)) {
                      discovered.add(s);
                    }
                  }),
            );
          }
          if (!progress.isLoading && !done.isCompleted) done.complete();
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );

  try {
    await Future.any(<Future<void>>[
      done.future.then(
        (_) => Future.wait(List<Future<void>>.of(pendingProbes)),
      ),
      Future<void>.delayed(const Duration(seconds: 9)),
    ]);
  } finally {
    await sub.cancel();
  }

  return _rankInstantStreams(discovered, const <StreamResult>[]);
}

(int?, int?) _parseEpisodeFromVideoUrl(String videoUrl) {
  final parts = videoUrl.split(':');
  if (parts.length >= 3) {
    final s = int.tryParse(parts[parts.length - 2]);
    final e = int.tryParse(parts[parts.length - 1]);
    if (s != null && e != null) return (s, e);
  }
  return (null, null);
}
