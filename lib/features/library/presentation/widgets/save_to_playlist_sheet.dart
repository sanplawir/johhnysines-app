import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/addons/data/builtin_addons.dart';
import '../../../../core/addons/models/addon_meta.dart' show kAddonItemSource;
import '../../../../core/domain/entity/multimedia_item.dart';
import '../../../../core/router/app_router.dart';
import '../library_provider.dart';
import '../library_state.dart';
import '../playlist_provider.dart';

/// Opens a saved movie or series from Bookmarks or a custom Playlist onto its
/// matching detail screen (AddonDetailScreen, TmdbMovieDetailsScreen, or
/// DetailsScreen).
Future<void> openSavedMultimediaItem(
  BuildContext context,
  MultimediaItem item,
) async {
  if (item.source == kAddonItemSource) {
    if (item.url.startsWith('tmdb:')) {
      final parsedId = item.tmdbId ?? int.tryParse(item.url.substring(5));
      if (parsedId != null && parsedId > 0) {
        final mediaType = item.contentType == MultimediaContentType.series
            ? 'tv'
            : 'movie';
        await TmdbDetailsRoute(
          movieId: parsedId,
          mediaType: mediaType,
          placeholderPoster: item.posterUrl.isNotEmpty ? item.posterUrl : null,
        ).push<void>(context);
        return;
      }
    }

    final type =
        (item.addonType != null && item.addonType!.trim().isNotEmpty)
        ? item.addonType!.trim()
        : (item.contentType == MultimediaContentType.series
              ? 'series'
              : 'movie');
    await AddonDetailRoute(
      type: type,
      id: item.url,
      addonUrl: item.addonUrl ?? BuiltInAddons.cinemetaUrl,
    ).push<void>(context);
    return;
  }

  await DetailsRoute($extra: DetailsRouteExtra(item: item)).push<void>(context);
}

/// Prompts the user to enter a playlist name (used for both Create and Rename).
Future<String?> showPlaylistNameDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String confirmLabel = 'Save',
}) async {
  final controller = TextEditingController(text: initialValue);
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      void submit() {
        final trimmed = controller.text.trim();
        if (trimmed.isEmpty) return;
        Navigator.of(dialogContext).pop(trimmed);
      }

      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => submit(),
          decoration: const InputDecoration(
            hintText: 'e.g. Sci-Fi Classics, Weekend Watch',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: submit,
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  controller.dispose();
  final trimmed = result?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Opens a centered modal dialog (friendly to Desktop, Mobile, and Android TV
/// D-pad) to toggle Library Bookmarks and manage custom playlist membership.
Future<void> showSaveToPlaylistDialog(
  BuildContext context,
  WidgetRef ref,
  MultimediaItem item,
) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _SaveToPlaylistDialog(item: item),
  );
}

class _SaveToPlaylistDialog extends ConsumerWidget {
  final MultimediaItem item;

  const _SaveToPlaylistDialog({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final playlists = ref.watch(playlistsProvider);
    final libraryState = ref.watch(libraryProvider);
    final isBookmarked = switch (libraryState) {
      LibrarySuccess(items: final items) =>
        items.any((e) => e.url.trim() == item.url.trim()),
      _ => false,
    };

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      title: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Save to Library',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 380),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Quick Library Bookmarks toggle
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  leading: Icon(
                    isBookmarked
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    color: isBookmarked ? theme.colorScheme.primary : null,
                  ),
                  title: const Text(
                    'Library Bookmarks',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    isBookmarked ? 'Saved in Bookmarks' : 'Tap to bookmark',
                  ),
                  trailing: Icon(
                    isBookmarked
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: isBookmarked
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  onTap: () async {
                    final notifier = ref.read(libraryProvider.notifier);
                    if (isBookmarked) {
                      await notifier.removeItem(item.url);
                    } else {
                      await notifier.addItem(item);
                    }
                  },
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Divider(height: 1),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Text(
                    'Playlists',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (playlists.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    child: Text(
                      'No playlists yet. Create one below to organize your movies and series.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ...playlists.map((playlist) {
                    final inPlaylist = playlist.containsUrl(item.url);
                    final count = playlist.items.length;
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      leading: Icon(
                        inPlaylist
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                        color: inPlaylist ? theme.colorScheme.primary : null,
                      ),
                      title: Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        count == 1 ? '1 title' : '$count titles',
                      ),
                      trailing: IconButton(
                        tooltip: 'Rename playlist',
                        icon: const Icon(Icons.edit_outlined, size: 18),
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
                      onTap: () async {
                        await ref
                            .read(playlistsProvider.notifier)
                            .toggleItem(playlist.id, item);
                      },
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
      actions: [
        FilledButton.icon(
          icon: const Icon(Icons.add_rounded),
          label: const Text('Create New Playlist'),
          onPressed: () async {
            final name = await showPlaylistNameDialog(
              context,
              title: 'Create New Playlist',
              confirmLabel: 'Create',
            );
            if (name == null) return;
            await ref
                .read(playlistsProvider.notifier)
                .createPlaylist(name, initialItem: item);
            if (!context.mounted) return;
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text('Added to "$name"')),
            );
          },
        ),
      ],
    );
  }
}
