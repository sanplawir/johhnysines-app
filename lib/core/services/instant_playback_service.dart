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

/// Primary OnStream-style navigation helper:
/// - Built-in / instant movies go straight into the player on 1 click.
/// - Series (which require season/episode selection) open the detail screen.
void openItemPrimaryAction(BuildContext context, MultimediaItem item) {
  if (item.source == kAddonItemSource) {
    if (item.contentType == MultimediaContentType.movie) {
      PlayerRoute(
        $extra: PlayerRouteExtra(item: item, videoUrl: item.url),
      ).push<void>(context);
      return;
    }
    AddonDetailRoute(
      type: item.addonType ?? 'series',
      id: item.url,
      addonUrl: item.addonUrl ?? BuiltInAddons.cinemetaUrl,
    ).push<void>(context);
    return;
  }

  DetailsRoute($extra: DetailsRouteExtra(item: item)).push<void>(context);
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

/// Resolves playable streams for zero-setup 1-click titles by racing built-in
/// direct-HTTP Nuvio scrapers first and also including any enabled Stremio
/// stream add-ons (such as Torrentio) in parallel.
///
/// Emits incremental snapshots through [onCandidates] and returns early as
/// soon as healthy direct-HTTP candidates arrive so playback starts smoothly
/// without waiting on slow scrapers or P2P torrents.
Future<List<StreamResult>> resolveInstantPlaybackStreams({
  required ProviderReader read,
  required MultimediaItem item,
  required String videoUrl,
  void Function(List<StreamResult> streams)? onCandidates,
  bool Function()? isCancelled,
}) async {
  // Ensure built-in Nuvio scrapers are seeded if user taps Play immediately on
  // cold first install.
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
    tmdbId = await read(nuvioTmdbServiceProvider).tmdbIdForImdbId(
      imdbId,
      type: isMovie ? 'movie' : 'tv',
    );
  }
  if (isCancelled?.call() ?? false) return const <StreamResult>[];

  final nuvioTargetId = tmdbId ?? imdbId ?? item.url;
  final addonRepoState = read(addonRepositoryProvider);
  final streamAddons = AddonStreamService.streamProvidersOf(
    addonRepoState.enabled,
  );

  final directLinks = <StreamResult>[];
  final torrentLinks = <StreamResult>[];
  final seenUrls = <String>{};

  void addResults(Iterable<StreamResult> incoming) {
    var added = false;
    for (final s in incoming) {
      final key = s.url.trim();
      if (key.isEmpty || !seenUrls.add(key)) continue;
      if (_isTorrentResult(s)) {
        torrentLinks.add(s);
      } else {
        directLinks.add(s);
      }
      added = true;
    }
    if (added) {
      onCandidates?.call(_rankInstantStreams(directLinks, torrentLinks));
    }
  }

  final nuvioService = read<NuvioStreamService>(nuvioStreamServiceProvider);
  final addonStreamService =
      read<AddonStreamService>(addonStreamServiceProvider);
  final converter =
      read<AddonStreamConverter>(addonStreamConverterProvider);

  final firstDirect = Completer<void>();
  var nuvioDone = false;
  var addonsDone = streamAddons.isEmpty;
  final allDone = Completer<void>();

  void checkComplete() {
    if (nuvioDone && addonsDone && !allDone.isCompleted) {
      allDone.complete();
    }
  }

  StreamSubscription<NuvioProgress>? nuvioSub;
  StreamSubscription<AddonStreamProgress>? addonSub;

  nuvioSub = nuvioService
      .resolve(
        tmdbId: nuvioTargetId,
        mediaType: isMovie ? 'movie' : 'tv',
        season: isMovie ? null : season,
        episode: isMovie ? null : episodeNum,
        personWaiting: true,
      )
      .listen(
        (progress) {
          if (isCancelled?.call() ?? false) return;
          if (progress.streams.isNotEmpty) {
            final converted = <StreamResult>[];
            for (final n in progress.streams) {
              if (!n.isTorrent) converted.add(n.toStreamResult());
            }
            for (final n in progress.streams) {
              if (n.isTorrent) converted.add(n.toStreamResult());
            }
            addResults(converted);
            if (directLinks.isNotEmpty && !firstDirect.isCompleted) {
              firstDirect.complete();
            }
          }
          if (!progress.isLoading) {
            nuvioDone = true;
            checkComplete();
          }
        },
        onError: (_) {
          nuvioDone = true;
          checkComplete();
        },
        onDone: () {
          nuvioDone = true;
          checkComplete();
        },
      );

  if (streamAddons.isNotEmpty) {
    final req = AddonStreamRequest(
      type:
          item.addonType ??
          (isMovie ? 'movie' : 'series'),
      contentId: item.url,
      videoId: episode == null ? null : videoUrl,
      season: season,
      episode: episodeNum,
      imdbId: imdbId,
      tmdbId: int.tryParse(tmdbId ?? '') ?? item.tmdbId,
      title: item.title,
      year: item.year,
    );
    addonSub = addonStreamService
        .resolve(
          addons: streamAddons,
          request: req,
          personWaiting: true,
        )
        .listen(
          (AddonStreamProgress progress) {
            if (isCancelled?.call() ?? false) return;
            if (progress.streams.isNotEmpty) {
              addResults(converter.toStreamResults(progress.streams));
              if (directLinks.isNotEmpty && !firstDirect.isCompleted) {
                firstDirect.complete();
              }
            }
            if (!progress.isLoading) {
              addonsDone = true;
              checkComplete();
            }
          },
          onError: (_) {
            addonsDone = true;
            checkComplete();
          },
          onDone: () {
            addonsDone = true;
            checkComplete();
          },
        );
  }

  try {
    // Wait up to 7s overall, or return cleanly ~900ms after the first direct
    // HTTP/HLS stream arrives so playback launches fast with zero dead wait.
    await Future.any(<Future<void>>[
      allDone.future,
      firstDirect.future.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 900)),
      ),
      Future<void>.delayed(const Duration(seconds: 7)),
    ]);
  } finally {
    await nuvioSub.cancel();
    await addonSub?.cancel();
  }

  return _rankInstantStreams(directLinks, torrentLinks);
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
