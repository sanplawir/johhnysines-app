/// Matches online subtitle candidates against the active video source's
/// playback duration so out-of-sync cuts and wrong-FPS subtitles are filtered
/// out before populating the Subtitles tab.
library;

/// SRT / WebVTT cue end timestamp after `-->`:
/// supports `HH:MM:SS,mmm`, `HH:MM:SS.mmm`, `MM:SS.mmm`, and `MM:SS,mmm`.
final RegExp _arrowEndTimestamp = RegExp(
  r'-->\s*(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?:[.,](\d{1,3}))?',
);

/// ASS / SSA Dialogue line: `Dialogue: Layer,Start,End,...`
final RegExp _assDialogueEnd = RegExp(
  r'^Dialogue:\s*[^,]*,\s*\d+:\d{2}:\d{2}[.,]\d{1,3}\s*,\s*(\d+):(\d{2}):(\d{2})[.,](\d{1,3})',
  multiLine: true,
  caseSensitive: false,
);

/// Extracts the latest cue end timestamp present in [text] (SRT, WebVTT, or
/// ASS/SSA), or null when no recognizable subtitle timestamps are found.
///
/// Works on either a full subtitle file or a tail slice (e.g. the last 8 KB).
Duration? extractSubtitleLastTimestamp(String text) {
  if (text.isEmpty) return null;
  Duration? maxEnd;

  void consider(Duration candidate) {
    if (maxEnd == null || candidate > maxEnd!) {
      maxEnd = candidate;
    }
  }

  for (final m in _arrowEndTimestamp.allMatches(text)) {
    final hours = m.group(1) != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
    final minutes = int.tryParse(m.group(2) ?? '') ?? 0;
    final seconds = int.tryParse(m.group(3) ?? '') ?? 0;
    final frac = m.group(4) ?? '0';
    final millis = int.tryParse(frac.padRight(3, '0').substring(0, 3)) ?? 0;
    consider(
      Duration(
        hours: hours,
        minutes: minutes,
        seconds: seconds,
        milliseconds: millis,
      ),
    );
  }

  if (maxEnd == null) {
    for (final m in _assDialogueEnd.allMatches(text)) {
      final hours = int.tryParse(m.group(1) ?? '') ?? 0;
      final minutes = int.tryParse(m.group(2) ?? '') ?? 0;
      final seconds = int.tryParse(m.group(3) ?? '') ?? 0;
      final centis = m.group(4) ?? '0';
      final millis =
          int.tryParse(centis.padRight(3, '0').substring(0, 3)) ?? 0;
      consider(
        Duration(
          hours: hours,
          minutes: minutes,
          seconds: seconds,
          milliseconds: millis,
        ),
      );
    }
  }

  return maxEnd;
}

/// Whether a subtitle track whose last cue ends at [subtitleDuration] matches
/// an active video source of length [videoDuration].
///
/// - Rejects tracks that overflow the video by more than 15 s (longer cut or
///   wrong frame rate).
/// - Rejects tracks that end more than 15% early (truncated file, wrong cut,
///   or wrong episode), while allowing normal silent end credits (typically
///   1%–12% of runtime).
bool subtitleMatchesVideoDuration({
  required Duration videoDuration,
  required Duration subtitleDuration,
}) {
  if (videoDuration < const Duration(minutes: 2)) return false;
  if (subtitleDuration <= Duration.zero) return false;
  final maxAllowed = videoDuration + const Duration(seconds: 15);
  if (subtitleDuration > maxAllowed) return false;
  final minAllowed = Duration(
    milliseconds: (videoDuration.inMilliseconds * 0.85).round(),
  );
  if (subtitleDuration < minAllowed) return false;
  return true;
}

/// Absolute gap in milliseconds between [videoDuration] and [subtitleDuration]
/// (smaller means closer end-of-dialogue match).
int subtitleDurationDeltaMs(
  Duration videoDuration,
  Duration subtitleDuration,
) => (videoDuration.inMilliseconds - subtitleDuration.inMilliseconds).abs();
