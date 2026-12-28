import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/router/app_router.dart';
import '../../../core/utils/layout_constants.dart';
import '../../../core/utils/responsive_breakpoints.dart';
import '../../../shared/widgets/thumbnail_error_placeholder.dart';
import '../../explore/data/explore_tmdb_provider.dart';

enum _FilmographyFilter { all, movie, tv }

class _PersonCredit {
  final int id;
  final String title;
  final String mediaType; // 'movie' or 'tv'
  final String? posterUrl;
  final String? character;
  final String? year;
  final double popularity;
  final int voteCount;
  final double voteAverage;

  const _PersonCredit({
    required this.id,
    required this.title,
    required this.mediaType,
    this.posterUrl,
    this.character,
    this.year,
    required this.popularity,
    required this.voteCount,
    required this.voteAverage,
  });
}

class PersonDetailsScreen extends ConsumerStatefulWidget {
  final int? personId;
  final String name;
  final String? initialProfileUrl;

  const PersonDetailsScreen({
    super.key,
    this.personId,
    required this.name,
    this.initialProfileUrl,
  });

  @override
  ConsumerState<PersonDetailsScreen> createState() =>
      _PersonDetailsScreenState();
}

class _PersonDetailsScreenState extends ConsumerState<PersonDetailsScreen> {
  bool _loading = true;
  bool _hasError = false;
  bool _bioExpanded = false;
  _FilmographyFilter _filter = _FilmographyFilter.all;

  String? _profileUrl;
  String? _department;
  String? _birthday;
  String? _deathday;
  String? _placeOfBirth;
  String? _biography;
  List<_PersonCredit> _credits = const [];

  @override
  void initState() {
    super.initState();
    _profileUrl = widget.initialProfileUrl;
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _hasError = false;
      });
    }

    try {
      final service = ref.read(tmdbServiceProvider);
      final id = widget.personId ?? await service.searchPersonId(widget.name);
      if (id == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _hasError = true;
          });
        }
        return;
      }

      final details = await service.getPersonDetails(id);
      if (details == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _hasError = true;
          });
        }
        return;
      }

      final profilePath = details['profile_path'] as String?;
      final resolvedProfile = (profilePath != null && profilePath.isNotEmpty)
          ? 'https://image.tmdb.org/t/p/h632$profilePath'
          : widget.initialProfileUrl;

      final combined = details['combined_credits'];
      final rawCast = (combined is Map && combined['cast'] is List)
          ? combined['cast'] as List
          : const <dynamic>[];
      final rawCrew = (combined is Map && combined['crew'] is List)
          ? combined['crew'] as List
          : const <dynamic>[];
      final sourceList = rawCast.isNotEmpty ? rawCast : rawCrew;

      final seen = <String>{};
      final parsed = <_PersonCredit>[];
      for (final entry in sourceList) {
        if (entry is! Map) continue;
        final mediaType = (entry['media_type'] as String?)?.toLowerCase();
        if (mediaType != 'movie' && mediaType != 'tv') continue;
        final creditId = (entry['id'] as num?)?.toInt();
        if (creditId == null || creditId <= 0) continue;
        final title = ((entry['title'] as String?) ??
                (entry['name'] as String?) ??
                '')
            .trim();
        if (title.isEmpty) continue;

        final key = '${mediaType}_$creditId';
        if (!seen.add(key)) continue;

        final posterPath = entry['poster_path'] as String?;
        final posterUrl = (posterPath != null && posterPath.isNotEmpty)
            ? 'https://image.tmdb.org/t/p/w342$posterPath'
            : null;
        final dateStr =
            (entry['release_date'] as String?) ??
            (entry['first_air_date'] as String?);
        final year = (dateStr != null && dateStr.length >= 4)
            ? dateStr.substring(0, 4)
            : null;
        final character = ((entry['character'] as String?) ??
                (entry['job'] as String?) ??
                '')
            .trim();

        parsed.add(
          _PersonCredit(
            id: creditId,
            title: title,
            mediaType: mediaType!,
            posterUrl: posterUrl,
            character: character.isEmpty ? null : character,
            year: year,
            popularity: (entry['popularity'] as num?)?.toDouble() ?? 0.0,
            voteCount: (entry['vote_count'] as num?)?.toInt() ?? 0,
            voteAverage: (entry['vote_average'] as num?)?.toDouble() ?? 0.0,
          ),
        );
      }

      parsed.sort((a, b) {
        final aHasPoster = a.posterUrl != null ? 1 : 0;
        final bHasPoster = b.posterUrl != null ? 1 : 0;
        if (aHasPoster != bHasPoster) return bHasPoster.compareTo(aHasPoster);

        final aNotable = a.voteCount >= 50 ? 1 : 0;
        final bNotable = b.voteCount >= 50 ? 1 : 0;
        if (aNotable != bNotable) return bNotable.compareTo(aNotable);

        final popCompare = b.popularity.compareTo(a.popularity);
        if (popCompare != 0) return popCompare;
        return b.voteCount.compareTo(a.voteCount);
      });

      if (!mounted) return;
      setState(() {
        _profileUrl = resolvedProfile;
        _department = (details['known_for_department'] as String?)?.trim();
        _birthday = (details['birthday'] as String?)?.trim();
        _deathday = (details['deathday'] as String?)?.trim();
        _placeOfBirth = (details['place_of_birth'] as String?)?.trim();
        _biography = (details['biography'] as String?)?.trim();
        _credits = parsed;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _hasError = true;
        });
      }
    }
  }

  List<_PersonCredit> get _filteredCredits {
    return switch (_filter) {
      _FilmographyFilter.all => _credits,
      _FilmographyFilter.movie =>
        _credits.where((c) => c.mediaType == 'movie').toList(),
      _FilmographyFilter.tv =>
        _credits.where((c) => c.mediaType == 'tv').toList(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLarge = context.isTabletOrLarger;
    final moviesCount = _credits.where((c) => c.mediaType == 'movie').length;
    final seriesCount = _credits.where((c) => c.mediaType == 'tv').length;
    final filtered = _filteredCredits;

    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(isLarge ? 24 : 16),
              child: _buildHeader(context, theme, isLarge),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_hasError)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_search_rounded,
                        size: 56,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Could not load filmography for ${widget.name}.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  isLarge ? 24 : 16,
                  4,
                  isLarge ? 24 : 16,
                  12,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Filmography',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('All (${_credits.length})'),
                      selected: _filter == _FilmographyFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = _FilmographyFilter.all),
                    ),
                    ChoiceChip(
                      label: Text('Movies ($moviesCount)'),
                      selected: _filter == _FilmographyFilter.movie,
                      onSelected: (_) =>
                          setState(() => _filter = _FilmographyFilter.movie),
                    ),
                    ChoiceChip(
                      label: Text('Series ($seriesCount)'),
                      selected: _filter == _FilmographyFilter.tv,
                      onSelected: (_) =>
                          setState(() => _filter = _FilmographyFilter.tv),
                    ),
                  ],
                ),
              ),
            ),
            if (filtered.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'No titles found in this category.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  isLarge ? 24 : 16,
                  4,
                  isLarge ? 24 : 16,
                  32,
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: isLarge ? 190 : 155,
                    childAspectRatio: 2 / 3.45,
                    crossAxisSpacing: LayoutConstants.spacingMd,
                    mainAxisSpacing: LayoutConstants.spacingMd,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _CreditCard(credit: filtered[index]),
                    childCount: filtered.length,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ThemeData theme, bool isLarge) {
    final portraitWidth = isLarge ? 150.0 : 108.0;
    final portraitHeight = isLarge ? 210.0 : 150.0;
    final bio = _biography ?? '';

    final metaLines = <String>[
      if (_department != null && _department!.isNotEmpty) _department!,
      if (_birthday != null && _birthday!.isNotEmpty)
        _deathday != null && _deathday!.isNotEmpty
            ? 'Born $_birthday • Died $_deathday'
            : 'Born $_birthday',
      if (_placeOfBirth != null && _placeOfBirth!.isNotEmpty) _placeOfBirth!,
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: portraitWidth,
            height: portraitHeight,
            child: (_profileUrl != null && _profileUrl!.isNotEmpty)
                ? CachedNetworkImage(
                    imageUrl: _profileUrl!,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => ThumbnailErrorPlaceholder(
                      label: widget.name,
                      iconSize: 40,
                    ),
                  )
                : ThumbnailErrorPlaceholder(
                    label: widget.name,
                    iconSize: 40,
                  ),
          ),
        ),
        SizedBox(width: isLarge ? 24 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.name,
                style: (isLarge
                        ? theme.textTheme.headlineMedium
                        : theme.textTheme.titleLarge)
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (metaLines.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final line in metaLines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      line,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
              if (bio.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  bio,
                  maxLines: _bioExpanded ? null : 4,
                  overflow: _bioExpanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
                if (bio.length > 180)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        setState(() => _bioExpanded = !_bioExpanded),
                    child: Text(_bioExpanded ? 'Show less' : 'Read more'),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CreditCard extends StatelessWidget {
  final _PersonCredit credit;

  const _CreditCard({required this.credit});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitleParts = <String>[
      if (credit.year != null && credit.year!.isNotEmpty) credit.year!,
      if (credit.character != null && credit.character!.isNotEmpty)
        credit.character!,
    ];

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          onTap: () {
            TmdbDetailsRoute(
              movieId: credit.id,
              mediaType: credit.mediaType,
              placeholderPoster: credit.posterUrl,
            ).push<void>(context);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (credit.posterUrl != null)
                      CachedNetworkImage(
                        imageUrl: credit.posterUrl!,
                        fit: BoxFit.cover,
                        errorWidget: (_, _, _) => ThumbnailErrorPlaceholder(
                          label: credit.title,
                          iconSize: 28,
                        ),
                      )
                    else
                      ThumbnailErrorPlaceholder(
                        label: credit.title,
                        iconSize: 28,
                      ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          credit.mediaType == 'tv' ? 'SERIES' : 'MOVIE',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                    if (credit.voteAverage > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.star_rounded,
                                color: Colors.amber,
                                size: 11,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                credit.voteAverage.toStringAsFixed(1),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      credit.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (subtitleParts.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitleParts.join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
