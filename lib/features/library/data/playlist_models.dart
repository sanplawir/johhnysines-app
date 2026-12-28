import '../../../core/domain/entity/multimedia_item.dart';

/// A user-created movie/series playlist stored locally in Library.
class UserPlaylist {
  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<MultimediaItem> items;

  const UserPlaylist({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.items,
  });

  bool containsUrl(String url) {
    final target = url.trim();
    if (target.isEmpty) return false;
    return items.any((item) => item.url.trim() == target);
  }

  UserPlaylist copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<MultimediaItem>? items,
  }) {
    return UserPlaylist(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'items': items.map((e) => e.toJson()).toList(),
    };
  }

  factory UserPlaylist.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    final rawItems = json['items'];
    final parsedItems = <MultimediaItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map) {
          try {
            parsedItems.add(
              MultimediaItem.fromJson(Map<String, dynamic>.from(entry)),
            );
          } catch (_) {
            // Skip malformed items without dropping the rest of the playlist.
          }
        }
      }
    }

    final createdRaw = json['createdAt'] as String?;
    final updatedRaw = json['updatedAt'] as String?;

    return UserPlaylist(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : 'pl_${now.microsecondsSinceEpoch}',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Untitled Playlist',
      createdAt: (createdRaw != null ? DateTime.tryParse(createdRaw) : null) ??
          now,
      updatedAt: (updatedRaw != null ? DateTime.tryParse(updatedRaw) : null) ??
          now,
      items: parsedItems,
    );
  }
}
