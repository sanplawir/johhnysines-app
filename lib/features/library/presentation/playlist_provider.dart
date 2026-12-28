import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/domain/entity/multimedia_item.dart';
import '../data/playlist_models.dart';

const String kUserPlaylistsPrefsKey = 'johhnysines_user_playlists_v1';

final playlistsProvider =
    NotifierProvider<PlaylistNotifier, List<UserPlaylist>>(
      PlaylistNotifier.new,
    );

class PlaylistNotifier extends Notifier<List<UserPlaylist>> {
  bool _hasLoaded = false;
  Future<void>? _loadFuture;
  Future<void> _writeChain = Future<void>.value();

  @override
  List<UserPlaylist> build() {
    _hasLoaded = false;
    _loadFuture = _loadFromPrefs();
    return const <UserPlaylist>[];
  }

  Future<void> ensureLoaded() async {
    if (_hasLoaded) return;
    await (_loadFuture ??= _loadFromPrefs());
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kUserPlaylistsPrefsKey);
      if (raw == null || raw.trim().isEmpty) {
        _hasLoaded = true;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final loaded = <UserPlaylist>[];
        for (final entry in decoded) {
          if (entry is Map) {
            try {
              loaded.add(
                UserPlaylist.fromJson(Map<String, dynamic>.from(entry)),
              );
            } catch (_) {
              // Ignore corrupt playlist entries safely.
            }
          }
        }
        if (state.isEmpty) {
          state = loaded;
        }
      }
    } catch (_) {
      // Fall back to empty list if SharedPreferences is unavailable.
    } finally {
      _hasLoaded = true;
    }
  }

  Future<void> _persist(List<UserPlaylist> playlists) {
    final encoded = jsonEncode(playlists.map((p) => p.toJson()).toList());
    _writeChain = _writeChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(kUserPlaylistsPrefsKey, encoded);
      } catch (_) {
        // Persistence errors shouldn't crash interactive UI flows.
      }
    });
    return _writeChain;
  }

  Future<UserPlaylist?> createPlaylist(
    String name, {
    MultimediaItem? initialItem,
  }) async {
    await ensureLoaded();
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;

    final now = DateTime.now();
    final playlist = UserPlaylist(
      id: 'pl_${now.microsecondsSinceEpoch}',
      name: trimmed,
      createdAt: now,
      updatedAt: now,
      items: initialItem != null ? <MultimediaItem>[initialItem] : const [],
    );

    final next = <UserPlaylist>[playlist, ...state];
    state = next;
    await _persist(next);
    return playlist;
  }

  Future<void> renamePlaylist(String playlistId, String newName) async {
    await ensureLoaded();
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;

    final now = DateTime.now();
    var changed = false;
    final next = state.map((playlist) {
      if (playlist.id != playlistId) return playlist;
      changed = true;
      return playlist.copyWith(name: trimmed, updatedAt: now);
    }).toList();

    if (!changed) return;
    state = next;
    await _persist(next);
  }

  Future<void> deletePlaylist(String playlistId) async {
    await ensureLoaded();
    final next = state.where((p) => p.id != playlistId).toList();
    if (next.length == state.length) return;
    state = next;
    await _persist(next);
  }

  /// Adds [item] to the front of [playlistId] if absent, or removes it if
  /// already present. Returns `true` when added and `false` when removed.
  Future<bool> toggleItem(String playlistId, MultimediaItem item) async {
    await ensureLoaded();
    final targetUrl = item.url.trim();
    if (targetUrl.isEmpty) return false;

    final now = DateTime.now();
    var added = false;
    var found = false;

    final next = state.map((playlist) {
      if (playlist.id != playlistId) return playlist;
      found = true;
      if (playlist.containsUrl(targetUrl)) {
        added = false;
        return playlist.copyWith(
          updatedAt: now,
          items: playlist.items
              .where((e) => e.url.trim() != targetUrl)
              .toList(),
        );
      } else {
        added = true;
        return playlist.copyWith(
          updatedAt: now,
          items: <MultimediaItem>[item, ...playlist.items],
        );
      }
    }).toList();

    if (!found) return false;
    state = next;
    await _persist(next);
    return added;
  }

  Future<void> removeItem(String playlistId, String itemUrl) async {
    await ensureLoaded();
    final targetUrl = itemUrl.trim();
    final now = DateTime.now();
    var changed = false;

    final next = state.map((playlist) {
      if (playlist.id != playlistId) return playlist;
      final filtered = playlist.items
          .where((e) => e.url.trim() != targetUrl)
          .toList();
      if (filtered.length == playlist.items.length) return playlist;
      changed = true;
      return playlist.copyWith(updatedAt: now, items: filtered);
    }).toList();

    if (!changed) return;
    state = next;
    await _persist(next);
  }

  bool isInAnyPlaylist(String itemUrl) {
    final target = itemUrl.trim();
    if (target.isEmpty) return false;
    return state.any((p) => p.containsUrl(target));
  }
}
