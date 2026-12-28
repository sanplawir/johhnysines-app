import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/utils/image_fallbacks.dart';
import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/thumbnail_error_placeholder.dart';
import '../../data/playlist_models.dart';
import '../playlist_provider.dart';
import 'save_to_playlist_sheet.dart';

Future<bool> _confirmDeletePlaylist(BuildContext context, String name) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete Playlist?'),
      content: Text('Delete "$name"? Your bookmarks will not be affected.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class PlaylistsTab extends ConsumerWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final theme = Theme.of(context);
    final isLarge = context.isTabletOrLarger;

    Future<void> handleCreate() async {
      final name = await showPlaylistNameDialog(
        context,
        title: 'Create New Playlist',
        confirmLabel: 'Create',
      );
      if (name != null) {
        await ref.read(playlistsProvider.notifier).createPlaylist(name);
      }
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            LayoutConstants.spacingMd,
            LayoutConstants.spacingMd,
            LayoutConstants.spacingMd,
            LayoutConstants.spacingSm,
          ),
          child: Row(
            children: [
              Text(
                'Your Playlists (${playlists.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: handleCreate,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New Playlist'),
              ),
            ],
          ),
        ),
        Expanded(
          child: playlists.isEmpty
              ? _buildEmptyState(context, handleCreate)
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(
                    LayoutConstants.spacingMd,
                    LayoutConstants.spacingSm,
                    LayoutConstants.spacingMd,
                    0,
                  ).copyWith(
                    bottom: LayoutConstants.shellBottomContentPadding(context),
                  ),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: isLarge ? 260 : 210,
                    childAspectRatio: 0.88,
                    crossAxisSpacing: LayoutConstants.spacingMd,
                    mainAxisSpacing: LayoutConstants.spacingMd,
                  ),
                  itemCount: playlists.length,
                  itemBuilder: (context, index) {
                    final playlist = playlists[index];
                    return _PlaylistCard(
                      playlist: playlist,
                      onOpen: () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                PlaylistDetailScreen(playlistId: playlist.id),
                          ),
                        );
                      },
                      onRename: () async {
                        final renamed = await showPlaylistNameDialog(
                          context,
                          title: 'Rename Playlist',
                          initialValue: playlist.name,
                          confirmLabel: 'Rename',
                        );
                        if (renamed != null) {
                          await ref
                              .read(playlistsProvider.notifier)
                              .renamePlaylist(playlist.id, renamed);
                        }
                      },
                      onDelete: () async {
                        final confirmed = await _confirmDeletePlaylist(
                          context,
                          playlist.name,
                        );
                        if (confirmed) {
                          await ref
                              .read(playlistsProvider.notifier)
                              .deletePlaylist(playlist.id);
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context, VoidCallback onCreate) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.playlist_play_rounded,
              size: 72,
              color: theme.dividerColor,
            ),
            const SizedBox(height: 16),
            Text(
              'No playlists yet',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Group your favorite movies and series into custom lists you can rename anytime.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create Playlist'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  final UserPlaylist playlist;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  const _PlaylistCard({
    required this.playlist,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = playlist.items.length;

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _PlaylistCollage(playlist: playlist)),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          playlist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          count == 1 ? '1 title' : '$count titles',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Rename playlist',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    onPressed: onRename,
                  ),
                  IconButton(
                    tooltip: 'Delete playlist',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: theme.colorScheme.error,
                    ),
                    onPressed: onDelete,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistCollage extends StatelessWidget {
  final UserPlaylist playlist;

  const _PlaylistCollage({required this.playlist});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final posters = playlist.items
        .take(4)
        .map(
          (item) => AppImageFallbacks.poster(item.posterUrl, label: item.title),
        )
        .toList();

    if (posters.isEmpty) {
      return Container(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        child: Center(
          child: Icon(
            Icons.movie_filter_outlined,
            size: 42,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
        ),
      );
    }

    if (posters.length == 1) {
      return _posterCell(
        posters.first ?? '',
        playlist.items.first.title,
      );
    }

    final tiles = List.generate(4, (i) {
      if (i < posters.length) {
        return _posterCell(posters[i] ?? '', playlist.items[i].title);
      }
      return Container(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      );
    });

    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: tiles[0]),
              const SizedBox(width: 2),
              Expanded(child: tiles[1]),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Row(
            children: [
              Expanded(child: tiles[2]),
              const SizedBox(width: 2),
              Expanded(child: tiles[3]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _posterCell(String url, String title) {
    if (url.isEmpty) {
      return ThumbnailErrorPlaceholder(label: title, iconSize: 24);
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      errorWidget: (_, _, _) =>
          ThumbnailErrorPlaceholder(label: title, iconSize: 24),
    );
  }
}

class PlaylistDetailScreen extends ConsumerWidget {
  final String playlistId;

  const PlaylistDetailScreen({super.key, required this.playlistId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final playlist = playlists
        .where((p) => p.id == playlistId)
        .firstOrNull;
    final theme = Theme.of(context);
    final isLarge = context.isTabletOrLarger;

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Playlist')),
        body: const Center(child: Text('Playlist not found.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
          IconButton(
            tooltip: 'Rename playlist',
            icon: const Icon(Icons.edit_rounded),
            onPressed: () async {
              final renamed = await showPlaylistNameDialog(
                context,
                title: 'Rename Playlist',
                initialValue: playlist.name,
                confirmLabel: 'Rename',
              );
              if (renamed != null) {
                await ref
                    .read(playlistsProvider.notifier)
                    .renamePlaylist(playlist.id, renamed);
              }
            },
          ),
          IconButton(
            tooltip: 'Delete playlist',
            icon: Icon(
              Icons.delete_outline_rounded,
              color: theme.colorScheme.error,
            ),
            onPressed: () async {
              final confirmed = await _confirmDeletePlaylist(
                context,
                playlist.name,
              );
              if (confirmed && context.mounted) {
                await ref
                    .read(playlistsProvider.notifier)
                    .deletePlaylist(playlist.id);
                if (context.mounted) Navigator.of(context).pop();
              }
            },
          ),
        ],
      ),
      body: playlist.items.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.video_library_outlined,
                      size: 64,
                      color: theme.dividerColor,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'This playlist is empty',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Open any movie or series and tap "Add to Playlist" to save it here.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(LayoutConstants.spacingMd),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: isLarge ? 190 : 155,
                childAspectRatio: 2 / 3.35,
                crossAxisSpacing: LayoutConstants.spacingMd,
                mainAxisSpacing: LayoutConstants.spacingMd,
              ),
              itemCount: playlist.items.length,
              itemBuilder: (context, index) {
                final item = playlist.items[index];
                final poster =
                    AppImageFallbacks.poster(
                      item.posterUrl,
                      label: item.title,
                    ) ??
                    '';
                return Card(
                  clipBehavior: Clip.antiAlias,
                  margin: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: InkWell(
                    onTap: () => openSavedMultimediaItem(context, item),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              poster.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: poster,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) =>
                                          ThumbnailErrorPlaceholder(
                                            label: item.title,
                                            iconSize: 28,
                                          ),
                                    )
                                  : ThumbnailErrorPlaceholder(
                                      label: item.title,
                                      iconSize: 28,
                                    ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: 'Remove from playlist',
                                    constraints: const BoxConstraints(
                                      minWidth: 30,
                                      minHeight: 30,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                    onPressed: () {
                                      ref
                                          .read(playlistsProvider.notifier)
                                          .removeItem(playlist.id, item.url);
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
