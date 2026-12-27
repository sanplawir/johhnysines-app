/// The qualities an HLS stream (or multi-resolution built-in stream set)
/// offers, as the player's Quality tab lists them, and which of them plays.
///
/// Pure, so the arithmetic is tested without an engine: the screen reads the
/// playlist and resolved streams, and the panel draws the rows.
library;

import '../../../core/domain/entity/multimedia_item.dart' show StreamResult;
import '../../../core/network/link_probe_service.dart' show HlsVariant;
import '../../../core/utils/stream_quality_sorter.dart' show qualityBadgeLabel;

/// Maps an arbitrary pixel height (such as a 1088-line H.264 decode or 854x480)
/// to its canonical standard resolution tier height.
int? snapToStandardHeight(int rawHeight) {
  if (rawHeight <= 0) return null;
  if (rawHeight >= 1800) return 2160;
  if (rawHeight >= 1260) return 1440;
  if (rawHeight >= 900) return 1080;
  if (rawHeight >= 600) return 720;
  if (rawHeight >= 420) return 480;
  if (rawHeight >= 280) return 360;
  return 240;
}

/// Extracts the canonical resolution height (`2160`, `1440`, `1080`, `720`,
/// `480`, `360`) from a [StreamResult]'s quality badge or label.
int? streamResolutionHeight(StreamResult stream) {
  final q = stream.quality;
  if (q != null && q > 0) {
    return snapToStandardHeight(q);
  }
  final badge = qualityBadgeLabel(stream);
  return switch (badge) {
    '4K' => 2160,
    '2K' => 1440,
    '1080p' => 1080,
    '720p' => 720,
    '480p' => 480,
    '360p' => 360,
    _ => null,
  };
}

/// Builds a unified, deduplicated resolution ladder (tallest first) combining:
/// 1. Native HLS master playlist variant heights ([hlsLadder]),
/// 2. Resolution tiers present across resolved [streams], and
/// 3. The currently rendering video's snapped height ([activeVideoHeight]).
List<int> combinedQualityLadder({
  required List<int> hlsLadder,
  required List<StreamResult> streams,
  double? activeVideoHeight,
}) {
  final heights = <int>{};
  for (final h in hlsLadder) {
    final snapped = snapToStandardHeight(h);
    if (snapped != null) heights.add(snapped);
  }
  for (final stream in streams) {
    final h = streamResolutionHeight(stream);
    if (h != null) heights.add(h);
  }
  if (activeVideoHeight != null && activeVideoHeight > 0) {
    final snapped = snapToStandardHeight(activeVideoHeight.round());
    if (snapped != null) heights.add(snapped);
  }
  final sorted = heights.toList()..sort((a, b) => b.compareTo(a));
  return sorted;
}

/// Returns the highest-ranked non-failed index in [streams] whose canonical
/// resolution height matches [targetHeight], or null if none matches.
int? bestStreamIndexForHeight(
  List<StreamResult> streams,
  int targetHeight, {
  Set<int> failed = const <int>{},
}) {
  int? fallback;
  for (var i = 0; i < streams.length; i++) {
    if (streamResolutionHeight(streams[i]) != targetHeight) continue;
    if (!failed.contains(i)) return i;
    fallback ??= i;
  }
  return fallback;
}

/// The heights [variants] offer, tallest first, each once: of several
/// variants at one height libVLC plays the highest bitrate, so one row says
/// it. A variant with no RESOLUTION says nothing about its height and is left
/// out, so a master without them offers no choice.
List<int> qualityLadderOf(Iterable<HlsVariant> variants) {
  final heights = <int>{
    for (final variant in variants)
      if (variant.height case final height? when height > 0) height,
  }.toList();
  heights.sort((a, b) => b.compareTo(a));
  return heights;
}

/// The height of [ladder] (tallest first) that plays under a cap of [cap]:
/// the tallest at or below it, or the lowest when every height is taller -
/// what libVLC and VLCKit do, measured. Null for an empty ladder.
int? heightUnderCap(int cap, List<int> ladder) {
  if (ladder.isEmpty) return null;
  for (final height in ladder) {
    if (height <= cap) return height;
  }
  return ladder.last;
}

/// The height of [ladder] nearest [videoHeight], the picture's height as the
/// engine reports it: a 1088-line decode is the 1080p rendition. Null when
/// either is unknown.
int? nearestLadderHeight(double? videoHeight, List<int> ladder) {
  if (videoHeight == null || videoHeight <= 0 || ladder.isEmpty) return null;
  var nearest = ladder.first;
  for (final height in ladder) {
    if ((height - videoHeight).abs() < (nearest - videoHeight).abs()) {
      nearest = height;
    }
  }
  return nearest;
}
