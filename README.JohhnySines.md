# JohhnySines

JohhnySines is based on SkyStream v2.9.0. The original project and its contributors retain their notices under the included GPL-3.0 license.

The shared app uses a labeled sidebar on a wide Windows window, a compact rail and directional focus on Android TV, and labeled bottom tabs on Android phones. One Android APK supports both Android layouts. The setup screen opens CloudStream Extensions, where **Add repository** suggests the supplied CSX URL. Adding a repository lists its extensions, and the viewer chooses which extension to install.

## Build

Use Flutter `3.47.7`. From the project root run `flutter pub get`, `flutter gen-l10n`, and `dart run build_runner build` before building.

- Windows x64 requires Visual Studio C++ Build Tools with CMake and the Windows SDK. With JDK 21 available, run `dart run packages/cs3_engine/tool/build_runtime.dart --java-home <jdk-path>` to bundle CloudStream's Java runtime. Build with `flutter build windows --release`. The Inno Setup definition is in `windows/packaging/exe/setup.iss`.
- Android requires JDK 25, Android Platform `37.0`, Build Tools `37.0.0`, and NDK `29.0.14206865`. Use `flutter build apk --debug` for device testing. Configure a dedicated release keystore in `android/key.properties` before producing a public release with `flutter build apk --release`.

The **Build JohhnySines packages** GitHub Actions workflow creates private build artifacts and SHA-256 digests when run in a private repository. For a signed Android release, supply the four `ANDROID_*` signing secrets documented by the workflow. Keep `android/key.properties` and keystore files outside the tracked release files. The Windows installer requires an Authenticode signing step if publisher verification is needed for public distribution.

## Download site

The public GitHub Pages repository serves the website from its static files. Set an entry in `releases.js` after the installer passes a device smoke test and its SHA-256 has been computed. Host release assets on the JohhnySines GitHub Releases page, or serve them under the site's `downloads/` directory. The main platform button links directly to the installer.
