import '../providers/device_info_provider.dart';

/// Compile-time TMDB constants and device-class-aware image-size resolution.
///
/// `_profile` is a set-once global because TMDB URLs are produced by pure
/// utility functions ([AppImageFallbacks]) and by model constructors
/// ([TmdbDetails], [MultimediaItem.fromTmdb]) that have no Riverpod `Ref`, and
/// device class does not change at runtime.
///
/// Its default corresponds to a phone, so anything that runs before
/// [setProfile] — the first frame on cold start — gets mobile-sized URLs.
class TmdbConfig {
  /// TMDB API key baked in at build time, passed with
  /// `flutter run --dart-define=TMDB_API_KEY=...`.
  ///
  /// Only the fallback for when the user has not configured a key.
  static const String buildTimeApiKey = String.fromEnvironment('TMDB_API_KEY');

  /// Built-in read-only fallback key so cast portraits, actor filmographies,
  /// and rich TMDB metadata work out of the box when no user/build key is set.
  static const String _builtInFallbackApiKey =
      '1865f43a0549ca50d341dd9ab8b29f49';

  /// User-supplied key from Settings, mirrored here from storage at boot by [setUserApiKey].
  static String _userApiKey = '';

  /// User-supplied key from Nuvio plugins screen, mirrored here by [setNuvioApiKey].
  static String _nuvioApiKey = '';

  /// The effective TMDB key: Settings first, then Nuvio plugins, then the
  /// build-time developer key, then the built-in read-only fallback key.
  static String get apiKey {
    if (_userApiKey.isNotEmpty) {
      return _userApiKey;
    } else if (_nuvioApiKey.isNotEmpty) {
      return _nuvioApiKey;
    } else if (buildTimeApiKey.isNotEmpty) {
      return buildTimeApiKey;
    } else {
      return _builtInFallbackApiKey;
    }
  }

  /// True when the key came from the user (Settings or Nuvio plugins) rather than the build.
  static bool get usingUserApiKey =>
      _userApiKey.isNotEmpty || _nuvioApiKey.isNotEmpty;

  /// Called at boot and whenever the user saves a new key in Settings.
  static void setUserApiKey(String? key) {
    _userApiKey = key?.trim() ?? '';
  }

  /// Called at boot and whenever the user saves a new key in Nuvio plugins screen.
  static void setNuvioApiKey(String? key) {
    _nuvioApiKey = key?.trim() ?? '';
  }

  static const String baseUrl = 'https://api.themoviedb.org/3';
  static const String _imageRoot = 'https://image.tmdb.org/t/p';

  static DeviceProfile _profile = const DeviceProfile();

  /// Called from `_MyAppState`'s `ref.listen(deviceProfileProvider, …)`.
  /// Idempotent; safe to call repeatedly.
  static void setProfile(DeviceProfile profile) {
    _profile = profile;
  }

  /// High-res sources on a TV (4K panels upscale `w1280` ~3× and look soft)
  /// and on a desktop OS (retina displays at large hero sizes hit the same
  /// wall). Tablet stays on mobile sizes: iPad-class screens render posters at
  /// ~200 dp wide, where `w500` is already adequate at 2× DPR.
  /// Desktop OS and high-RAM TVs get full high-res artwork; low/standard TVs
  /// and phones use w1280/w500 (or w342 on low-RAM devices) to keep memory and
  /// raster frame times smooth.
  static bool get _needsHighRes =>
      _profile.isDesktopOS || (_profile.isTv && _profile.tier == DeviceTier.high);

  /// Desktop / 6GB+ TV get `original`; standard TV & mobile use `w1280`.
  static String get backdropSizeUrl =>
      '$_imageRoot/${_needsHighRes ? 'original' : 'w1280'}';

  static String get posterSizeUrl {
    if (_needsHighRes) return '$_imageRoot/w780';
    if (_profile.isLowEnd) return '$_imageRoot/w342';
    return '$_imageRoot/w500';
  }

  /// Cast head-shot and thumbnail size.
  static String get profileSizeUrl =>
      '$_imageRoot/${_needsHighRes ? 'h632' : 'w185'}';

  /// Generic fallback for logos, stills and anything without its own size.
  static String get imageBaseUrl => posterSizeUrl;
}
