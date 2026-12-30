/// Unified in-player source chooser opened from "Choose Source" (on startup
/// failure) or "Switch Add-on" (from the player's Sources tab).
///
/// Lets the user choose between:
///  - Built-in Direct sources (JohhnySines instant streams),
///  - All installed Stremio stream add-ons (Torrentio, CineStream,
///    MediaFusion, Comet, etc.) together or individually by add-on chip.
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/addons/data/addon_client.dart';
import '../../../../core/addons/data/addon_own_links.dart';
import '../../../../core/addons/data/addon_playback_launcher.dart';
import '../../../../core/addons/data/addon_repository.dart';
import '../../../../core/addons/data/addon_stream_service.dart';
import '../../../../core/addons/models/addon_manifest.dart';
import '../../../../core/addons/models/addon_stream_source.dart';
import '../../../../core/domain/entity/multimedia_item.dart';
import '../../../../core/services/instant_playback_service.dart'
    show resolveInstantPlaybackStreams;
import '../../../../shared/focus/app_focus.dart';
import '../../../../shared/focus/row_traversal.dart';
import '../../../sources/presentation/source_sheet_widgets.dart';
import '../../domain/source_row_status.dart' show sourceRowLabel;
import 'panel/player_panel_labels.dart' show sourceFactsOf;

/// Result returned when the viewer selects a stream from
/// [PlayerSourceChooserSheet].
@immutable
class PlayerSourceChoice {
  const PlayerSourceChoice({
    required this.streams,
    required this.selectedIndex,
    required this.isBuiltInDirect,
    this.streamAddonUrl,
    this.sourceName,
  });

  final List<StreamResult> streams;
  final int selectedIndex;
  final bool isBuiltInDirect;
  final String? streamAddonUrl;
  final String? sourceName;
}

/// Builds an [AddonStreamRequest] for any player [item] / [videoUrl] /
/// [episode], extracting IMDb / TMDB ids and season/episode numbers cleanly.
AddonStreamRequest buildAddonStreamRequestForPlayer({
  required MultimediaItem item,
  required String videoUrl,
  Episode? episode,
  String? resolvedImdbId,
}) {
  final isSeries =
      episode != null ||
      item.contentType == MultimediaContentType.series ||
      item.contentType == MultimediaContentType.anime ||
      item.addonType == 'series';
  final type = item.addonType?.trim().isNotEmpty == true
      ? item.addonType!.trim()
      : (isSeries ? 'series' : 'movie');

  String? extractImdb(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'\b(tt\d{5,})\b').firstMatch(raw);
    return match?.group(1);
  }

  int? extractTmdb(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'tmdb:(\d+)').firstMatch(raw);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  final imdbId =
      resolvedImdbId ??
      extractImdb(item.imdbId) ??
      extractImdb(item.url) ??
      extractImdb(videoUrl);
  final tmdbId =
      item.tmdbId ?? extractTmdb(item.url) ?? extractTmdb(videoUrl);

  int? season = episode?.season;
  int? epNum = episode?.episode;
  if (isSeries && (season == null || season <= 0 || epNum == null || epNum <= 0)) {
    final seMatch = RegExp(r':(\d+):(\d+)$').firstMatch(videoUrl.trim());
    if (seMatch != null) {
      season = int.tryParse(seMatch.group(1)!);
      epNum = int.tryParse(seMatch.group(2)!);
    }
  }
  final validSeason = season != null && season > 0 ? season : null;
  final validEpisode = epNum != null && epNum > 0 ? epNum : null;

  final contentId = imdbId ?? (tmdbId != null ? 'tmdb:$tmdbId' : item.url);
  final String? videoId;
  if (isSeries && validSeason != null && validEpisode != null) {
    if (imdbId != null) {
      videoId = '$imdbId:$validSeason:$validEpisode';
    } else if (videoUrl.contains(':')) {
      videoId = videoUrl;
    } else {
      videoId = '$contentId:$validSeason:$validEpisode';
    }
  } else {
    videoId = null;
  }

  return AddonStreamRequest(
    type: type,
    contentId: contentId,
    videoId: videoId,
    season: validSeason,
    episode: validEpisode,
    imdbId: imdbId,
    tmdbId: tmdbId,
    title: item.title,
    year: item.year,
  );
}

/// Modal chooser that lets the viewer pick Built-in Direct or any installed
/// Stremio stream add-on (Torrentio, CineStream, etc.) without leaving the
/// player.
class PlayerSourceChooserSheet extends ConsumerStatefulWidget {
  const PlayerSourceChooserSheet({
    super.key,
    required this.item,
    required this.videoUrl,
    this.episode,
    this.directStreams = const <StreamResult>[],
    this.preferAddonsFirst = true,
  });

  final MultimediaItem item;
  final String videoUrl;
  final Episode? episode;
  final List<StreamResult> directStreams;
  final bool preferAddonsFirst;

  static Future<PlayerSourceChoice?> open(
    BuildContext context, {
    required MultimediaItem item,
    required String videoUrl,
    Episode? episode,
    List<StreamResult> directStreams = const <StreamResult>[],
    bool preferAddonsFirst = true,
  }) {
    return showDialog<PlayerSourceChoice>(
      context: context,
      barrierDismissible: true,
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.65),
      builder: (_) => PlayerSourceChooserSheet(
        item: item,
        videoUrl: videoUrl,
        episode: episode,
        directStreams: directStreams,
        preferAddonsFirst: preferAddonsFirst,
      ),
    );
  }

  @override
  ConsumerState<PlayerSourceChooserSheet> createState() =>
      _PlayerSourceChooserSheetState();
}

enum _ChooserBucket { direct, allAddons, singleAddon }

class _PlayerSourceChooserSheetState
    extends ConsumerState<PlayerSourceChooserSheet> {
  static const String _kAllAddonsKey = '__all_addons__';
  static const String _kDirectKey = '__direct__';

  List<ManagedAddon> _streamAddons = const <ManagedAddon>[];
  List<StreamResult> _directStreams = const <StreamResult>[];
  bool _loadingDirect = false;

  String _selectedKey = _kDirectKey;
  String? _qualityFilter; // null = All, or '4K', '1080p', '720p'
  String? _statusMessage;

  StreamSubscription<AddonStreamProgress>? _addonSub;
  AddonStreamProgress _addonProgress = const AddonStreamProgress();
  final Set<String> _queriedAddonIds = <String>{};
  String? _resolvedImdbId;
  bool _disposed = false;

  _ChooserBucket get _bucket {
    if (_selectedKey == _kDirectKey) return _ChooserBucket.direct;
    if (_selectedKey == _kAllAddonsKey) return _ChooserBucket.allAddons;
    return _ChooserBucket.singleAddon;
  }

  @override
  void initState() {
    super.initState();
    _directStreams = List<StreamResult>.of(widget.directStreams);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_init()));
  }

  @override
  void dispose() {
    _disposed = true;
    _addonSub?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    if (ref.read(addonRepositoryProvider).isLoading) {
      await ref.read(addonRepositoryProvider.notifier).load();
    }
    if (_disposed || !mounted) return;

    final addons = AddonStreamService.streamProvidersOf(
      ref.read(addonRepositoryProvider).enabled,
    );
    setState(() {
      _streamAddons = addons;
      if (widget.preferAddonsFirst && addons.isNotEmpty) {
        _selectedKey = addons.length > 1 ? _kAllAddonsKey : addons.first.id;
      } else {
        _selectedKey = _kDirectKey;
      }
    });

    if (addons.isNotEmpty && _selectedKey != _kDirectKey) {
      await _queryAddons(
        only: _selectedKey == _kAllAddonsKey ? null : <String>{_selectedKey},
      );
    } else if (_directStreams.isEmpty) {
      await _refreshDirect();
    }
  }

  Future<String?> _ensureImdbId() async {
    if (_resolvedImdbId != null) return _resolvedImdbId;
    final initial = buildAddonStreamRequestForPlayer(
      item: widget.item,
      videoUrl: widget.videoUrl,
      episode: widget.episode,
    );
    if (initial.imdbId != null && initial.imdbId!.isNotEmpty) {
      _resolvedImdbId = initial.imdbId;
      return _resolvedImdbId;
    }
    if (widget.item.title.trim().isEmpty) return null;
    try {
      final resolved = await ref
          .read(addonClientProvider)
          .resolveImdbId(
            title: widget.item.title,
            type: initial.type,
            year: widget.item.year,
          );
      if (resolved != null && resolved.isNotEmpty) {
        _resolvedImdbId = resolved;
      }
    } catch (_) {
      // Fall back to existing contentId / tmdbId.
    }
    return _resolvedImdbId;
  }

  Future<void> _queryAddons({
    Set<String>? only,
    bool forceRefresh = false,
  }) async {
    if (_streamAddons.isEmpty) return;
    final targetIds = only ?? <String>{for (final a in _streamAddons) a.id};
    if (!forceRefresh &&
        _queriedAddonIds.containsAll(targetIds) &&
        !_addonProgress.isLoading) {
      return;
    }
    await _addonSub?.cancel();
    if (_disposed || !mounted) return;

    setState(() {
      _addonProgress = AddonStreamProgress(
        streams: forceRefresh ? const [] : _addonProgress.streams,
        statuses: forceRefresh ? const [] : _addonProgress.statuses,
        completedCount: 0,
        totalCount: targetIds.length,
        isLoading: true,
      );
    });

    final imdb = await _ensureImdbId();
    if (_disposed || !mounted) return;

    final request = buildAddonStreamRequestForPlayer(
      item: widget.item,
      videoUrl: widget.videoUrl,
      episode: widget.episode,
      resolvedImdbId: imdb,
    );

    final priorStreams = forceRefresh
        ? const <AddonStreamSource>[]
        : _addonProgress.streams
              .where((s) => !targetIds.contains(s.addonId))
              .toList(growable: false);
    final priorStatuses = forceRefresh
        ? const <AddonQueryStatus>[]
        : _addonProgress.statuses.toList(growable: false);

    _addonSub = ref
        .read(addonStreamServiceProvider)
        .resolve(
          addons: _streamAddons,
          request: request,
          forceRefresh: forceRefresh,
          personWaiting: true,
          only: only,
        )
        .listen(
          (progress) {
            if (_disposed || !mounted) return;
            if (!progress.isLoading) {
              _queriedAddonIds.addAll(targetIds);
            }
            final mergedStreams = <AddonStreamSource>[
              ...priorStreams,
              ...progress.streams,
            ];
            final ranked = rankAddonStreams(
              mergedStreams,
              title: widget.item.title,
              year: widget.item.year,
            );
            final newStatusNames = {
              for (final s in progress.statuses) s.addonName,
            };
            final mergedStatuses = <AddonQueryStatus>[
              for (final s in priorStatuses)
                if (!newStatusNames.contains(s.addonName)) s,
              ...progress.statuses,
            ];
            setState(() {
              _addonProgress = AddonStreamProgress(
                streams: ranked,
                statuses: mergedStatuses,
                completedCount: progress.completedCount,
                totalCount: progress.totalCount,
                isLoading: progress.isLoading,
                error: progress.error,
              );
            });
          },
          onError: (Object error) {
            if (_disposed || !mounted) return;
            setState(() {
              _addonProgress = AddonStreamProgress(
                streams: _addonProgress.streams,
                statuses: _addonProgress.statuses,
                isLoading: false,
                error: 'Could not query add-ons: $error',
              );
            });
          },
        );
  }

  Future<void> _refreshDirect() async {
    if (_loadingDirect) return;
    setState(() => _loadingDirect = true);
    try {
      final streams = await resolveInstantPlaybackStreams(
        read: ref.read,
        item: widget.item,
        videoUrl: widget.videoUrl,
        isCancelled: () => _disposed,
      );
      if (_disposed || !mounted) return;
      setState(() {
        if (streams.isNotEmpty) {
          _directStreams = streams;
        }
        _loadingDirect = false;
      });
    } catch (_) {
      if (_disposed || !mounted) return;
      setState(() => _loadingDirect = false);
    }
  }

  void _selectSourceBucket(String key) {
    if (_selectedKey == key) return;
    setState(() {
      _selectedKey = key;
      _qualityFilter = null;
    });
    if (key == _kDirectKey) {
      if (_directStreams.isEmpty) unawaited(_refreshDirect());
    } else if (key == _kAllAddonsKey) {
      unawaited(_queryAddons());
    } else {
      unawaited(_queryAddons(only: <String>{key}));
    }
  }

  List<AddonStreamSource> get _visibleAddonStreams {
    final streams = _addonProgress.streams.where((s) {
      if (_bucket == _ChooserBucket.singleAddon && s.addonId != _selectedKey) {
        return false;
      }
      if (_qualityFilter != null && s.qualityLabel != _qualityFilter) {
        return false;
      }
      return s.isPlayable || s.isExternal;
    });
    return streams.toList(growable: false);
  }

  List<StreamResult> get _visibleDirectStreams {
    if (_qualityFilter == null) return _directStreams;
    return _directStreams
        .where((s) => sourceFactsOf(s).quality == _qualityFilter)
        .toList(growable: false);
  }

  Future<void> _pickAddonStream(AddonStreamSource stream) async {
    if (stream.isExternal) {
      final uri = stream.launchUrl == null
          ? null
          : Uri.tryParse(stream.launchUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    final playable = _visibleAddonStreams
        .where((s) => s.isPlayable)
        .toList(growable: false);
    final resolved = await viaDebrid(
      ref.read,
      stream,
      onStatus: (status) {
        if (mounted) setState(() => _statusMessage = status);
      },
    );
    if (_disposed || !mounted) return;

    final converter = ref.read(addonStreamConverterProvider);
    final results = converter.toStreamResults(playable, selected: resolved);
    if (results.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This add-on source has no playable link.')),
      );
      return;
    }

    final install = _streamAddons.firstWhereOrNull(
      (a) => a.id == resolved.addonId,
    );
    Navigator.of(context).pop(
      PlayerSourceChoice(
        streams: results,
        selectedIndex: 0,
        isBuiltInDirect: false,
        streamAddonUrl: install?.manifestUrl,
        sourceName: resolved.addonName,
      ),
    );
  }

  void _pickDirectStream(StreamResult stream) {
    final idx = _directStreams.indexOf(stream);
    Navigator.of(context).pop(
      PlayerSourceChoice(
        streams: _directStreams,
        selectedIndex: idx >= 0 ? idx : 0,
        isBuiltInDirect: true,
        sourceName: 'Direct',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final glass = GlassPalette.of(context);
    final ep = widget.episode;
    final subtitle = ep != null && ep.season > 0 && ep.episode > 0
        ? '${widget.item.title} · S${ep.season} E${ep.episode}'
        : widget.item.title;

    return GlassSheetScaffold(
      title: 'Choose Source',
      subtitle: subtitle,
      actions: [
        Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: cs.primary.withValues(alpha: 0.15),
          ),
          child: IconButton(
            tooltip: 'Refresh',
            visualDensity: VisualDensity.standard,
            icon: Icon(
              Icons.refresh_rounded,
              size: kSourceSheetHeaderIcon,
              color: cs.primary,
            ),
            onPressed: () {
              if (_bucket == _ChooserBucket.direct) {
                unawaited(_refreshDirect());
              } else {
                unawaited(
                  _queryAddons(
                    only: _bucket == _ChooserBucket.singleAddon
                        ? <String>{_selectedKey}
                        : null,
                    forceRefresh: true,
                  ),
                );
              }
            },
          ),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FocusTraversalGroup(
            policy: RowTraversalPolicy(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Primary Source / Add-on selector rail: Direct + All Add-ons +
                // every installed stream add-on (Torrentio, CineStream, etc.).
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSourceSheetGutter,
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: SourceFilterChip(
                            text: _directStreams.isNotEmpty
                                ? 'Direct (${_directStreams.length})'
                                : 'Direct',
                            selected: _selectedKey == _kDirectKey,
                            outline: glass.tint(0.15),
                            onSelected: (_) => _selectSourceBucket(_kDirectKey),
                          ),
                        ),
                        if (_streamAddons.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: SourceFilterChip(
                              text: 'All Add-ons',
                              selected: _selectedKey == _kAllAddonsKey,
                              outline: glass.tint(0.15),
                              onSelected: (_) =>
                                  _selectSourceBucket(_kAllAddonsKey),
                            ),
                          ),
                        for (final addon in _streamAddons)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: SourceFilterChip(
                              text: addon.displayName,
                              selected: _selectedKey == addon.id,
                              outline: glass.tint(0.15),
                              onSelected: (_) => _selectSourceBucket(addon.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // Optional quality filter chips (4K / 1080p / 720p)
                _buildQualityRail(glass),

                // Status / progress strip
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kSourceSheetGutter,
                    4,
                    kSourceSheetGutter,
                    4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _statusLine(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _isBusy ? cs.primary : cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (_isBusy)
                        SizedBox(
                          width: 72,
                          child: LinearProgressIndicator(
                            minHeight: 2.5,
                            backgroundColor: glass.ink.withValues(alpha: 0.1),
                            valueColor: AlwaysStoppedAnimation(cs.primary),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: _bucket == _ChooserBucket.direct
                ? _buildDirectList(theme, cs, glass)
                : _buildAddonList(theme, cs, glass),
          ),
        ],
      ),
    );
  }

  bool get _isBusy =>
      _statusMessage != null ||
      (_bucket == _ChooserBucket.direct
          ? _loadingDirect
          : _addonProgress.isLoading);

  String _statusLine() {
    if (_statusMessage != null) return _statusMessage!;
    if (_bucket == _ChooserBucket.direct) {
      if (_loadingDirect) return 'Checking built-in direct sources…';
      return '${_visibleDirectStreams.length} direct source(s)';
    }
    if (_streamAddons.isEmpty) {
      return 'No stream add-ons installed yet';
    }
    if (_addonProgress.isLoading) {
      return 'Loading streams from add-ons… '
          '${_addonProgress.completedCount}/${_addonProgress.totalCount}';
    }
    final count = _visibleAddonStreams.length;
    if (_bucket == _ChooserBucket.singleAddon) {
      final addon = _streamAddons.firstWhereOrNull((a) => a.id == _selectedKey);
      return '$count stream(s) from ${addon?.displayName ?? 'add-on'}';
    }
    return '$count stream(s) from ${_streamAddons.length} installed add-on(s)';
  }

  Widget _buildQualityRail(GlassPalette glass) {
    final present = <String>{};
    if (_bucket == _ChooserBucket.direct) {
      for (final s in _directStreams) {
        final q = sourceFactsOf(s).quality;
        if (q != null) present.add(q);
      }
    } else {
      for (final s in _addonProgress.streams) {
        if (_bucket == _ChooserBucket.singleAddon &&
            s.addonId != _selectedKey) {
          continue;
        }
        if (s.qualityScore >= 720) present.add(s.qualityLabel);
      }
    }
    const order = <String>['1080p', '720p', '4K', '480p'];
    final tiers = <String>[
      for (final t in order)
        if (present.contains(t)) t,
    ];
    if (tiers.length < 2) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        height: 32,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: kSourceSheetGutter),
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: SourceFilterChip(
                text: 'All',
                selected: _qualityFilter == null,
                outline: glass.tint(0.15),
                onSelected: (_) => setState(() => _qualityFilter = null),
              ),
            ),
            for (final tier in tiers)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: SourceFilterChip(
                  text: tier,
                  selected: _qualityFilter == tier,
                  outline: glass.tint(0.15),
                  onSelected: (selected) =>
                      setState(() => _qualityFilter = selected ? tier : null),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDirectList(
    ThemeData theme,
    ColorScheme cs,
    GlassPalette glass,
  ) {
    final rows = _visibleDirectStreams;
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _loadingDirect
              ? Text(
                  'Finding direct sources…',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 38,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _streamAddons.isNotEmpty
                          ? 'No built-in direct sources were found. Pick one of your installed add-ons above.'
                          : 'No built-in direct sources were found. Install a Stremio add-on (like Torrentio or CineStream) in Add-ons for more sources.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(_refreshDirect()),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Retry Direct'),
                    ),
                  ],
                ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        kSourceSheetGutter,
        4,
        kSourceSheetGutter,
        16,
      ),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final stream = rows[index];
        final facts = sourceFactsOf(stream);
        return DpadFocusable(
          autofocus: index == 0,
          onSelect: () => _pickDirectStream(stream),
          child: const SizedBox.shrink(),
          builder: (context, state, _) {
            final focused = showFocusIndicator(context, state.focused);
            return GlassRow(
              focused: focused,
              accented: index == 0,
              onTap: () => _pickDirectStream(stream),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            QualityBadge(resolution: facts.quality ?? 'Auto'),
                            SourceTag(
                              text: 'DIRECT',
                              container: cs.primaryContainer,
                              onContainer: cs.onPrimaryContainer,
                            ),
                            if (facts.size != null)
                              Text(
                                facts.size!,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          sourceRowLabel(stream),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: glass.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.play_arrow_rounded, color: cs.primary, size: 22),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAddonList(
    ThemeData theme,
    ColorScheme cs,
    GlassPalette glass,
  ) {
    final rows = _visibleAddonStreams;
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _addonProgress.isLoading
              ? Text(
                  'Asking installed add-ons…',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.extension_off_outlined,
                      size: 38,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _addonProgress.error ??
                          'No streams returned by this add-on. Try another add-on chip above or refresh.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(
                        _queryAddons(
                          only: _bucket == _ChooserBucket.singleAddon
                              ? <String>{_selectedKey}
                              : null,
                          forceRefresh: true,
                        ),
                      ),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        kSourceSheetGutter,
        4,
        kSourceSheetGutter,
        16,
      ),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final stream = rows[index];
        final size = stream.sizeLabel;
        return DpadFocusable(
          autofocus: index == 0,
          onSelect: () => unawaited(_pickAddonStream(stream)),
          child: const SizedBox.shrink(),
          builder: (context, state, _) {
            final focused = showFocusIndicator(context, state.focused);
            return GlassRow(
              focused: focused,
              accented: index == 0,
              onTap: () => unawaited(_pickAddonStream(stream)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            QualityBadge(resolution: stream.qualityLabel),
                            SourceTag(
                              text: stream.addonName.toUpperCase(),
                              container: cs.primaryContainer,
                              onContainer: cs.onPrimaryContainer,
                            ),
                            if (stream.isDolbyVision)
                              SourceTag(
                                text: 'DV',
                                container: cs.errorContainer,
                                onContainer: cs.onErrorContainer,
                              )
                            else if (stream.isHdr)
                              SourceTag(
                                text: 'HDR',
                                container: cs.tertiaryContainer,
                                onContainer: cs.onTertiaryContainer,
                              ),
                            if (stream.isTorrent)
                              SourceTag(
                                text: 'TORRENT',
                                container: cs.secondaryContainer,
                                onContainer: cs.onSecondaryContainer,
                              ),
                            if (stream.isCachedDebrid)
                              SourceTag(
                                text: 'CACHED',
                                container: cs.tertiaryContainer,
                                onContainer: cs.onTertiaryContainer,
                              ),
                            if (size != null)
                              Text(
                                size,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (stream.seeders != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.people_alt_outlined,
                                    size: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '${stream.seeders}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          stream.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: glass.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          stream.subtitleLine,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    stream.isExternal
                        ? Icons.open_in_new_rounded
                        : Icons.play_arrow_rounded,
                    color: cs.primary,
                    size: 22,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
