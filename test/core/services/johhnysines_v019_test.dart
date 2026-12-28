import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skystream/core/config/tmdb_config.dart';
import 'package:skystream/core/domain/entity/multimedia_item.dart';
import 'package:skystream/core/models/tmdb_details.dart';
import 'package:skystream/core/nuvio/data/nuvio_tmdb.dart';
import 'package:skystream/features/details/presentation/person_details_screen.dart';
import 'package:skystream/features/details/presentation/widgets/movie_cast_list.dart';
import 'package:skystream/features/library/data/playlist_models.dart';
import 'package:skystream/features/library/presentation/playlist_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleMovie = MultimediaItem(
    title: 'Dune',
    url: 'tt1160419',
    posterUrl: 'https://example.com/dune.jpg',
    contentType: MultimediaContentType.movie,
    source: 'addon',
    addonType: 'movie',
    tmdbId: 438631,
  );

  final sampleSeries = MultimediaItem(
    title: 'Severance',
    url: 'tt11280740',
    posterUrl: 'https://example.com/severance.jpg',
    contentType: MultimediaContentType.series,
    source: 'addon',
    addonType: 'series',
  );

  test('UserPlaylist JSON round-trip and containsUrl', () {
    final now = DateTime.utc(2026, 12, 28, 12, 0);
    final playlist = UserPlaylist(
      id: 'pl_1',
      name: 'Sci-Fi Picks',
      createdAt: now,
      updatedAt: now,
      items: [sampleMovie],
    );

    final decoded = UserPlaylist.fromJson(playlist.toJson());
    expect(decoded.id, 'pl_1');
    expect(decoded.name, 'Sci-Fi Picks');
    expect(decoded.items.length, 1);
    expect(decoded.items.first.title, 'Dune');
    expect(decoded.containsUrl('tt1160419'), isTrue);
    expect(decoded.containsUrl('  tt1160419  '), isTrue);
    expect(decoded.containsUrl('tt9999999'), isFalse);
  });

  test('PlaylistNotifier create, rename, toggle, remove, delete, persist', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(playlistsProvider.notifier);
    final created = await notifier.createPlaylist(
      '  Weekend Watch  ',
      initialItem: sampleMovie,
    );
    expect(created, isNotNull);
    expect(created!.name, 'Weekend Watch');
    expect(notifier.isInAnyPlaylist(sampleMovie.url), isTrue);

    await notifier.renamePlaylist(created.id, 'Favorite Sci-Fi');
    expect(container.read(playlistsProvider).single.name, 'Favorite Sci-Fi');

    final addedSeries = await notifier.toggleItem(created.id, sampleSeries);
    expect(addedSeries, isTrue);
    expect(container.read(playlistsProvider).single.items.length, 2);

    final removedMovie = await notifier.toggleItem(created.id, sampleMovie);
    expect(removedMovie, isFalse);
    expect(notifier.isInAnyPlaylist(sampleMovie.url), isFalse);
    expect(notifier.isInAnyPlaylist(sampleSeries.url), isTrue);

    // Confirm persisted into a brand-new container
    final container2 = ProviderContainer();
    addTearDown(container2.dispose);
    await container2.read(playlistsProvider.notifier).ensureLoaded();
    final reloaded = container2.read(playlistsProvider);
    expect(reloaded.length, 1);
    expect(reloaded.first.name, 'Favorite Sci-Fi');
    expect(reloaded.first.items.single.url, sampleSeries.url);

    await notifier.removeItem(created.id, sampleSeries.url);
    expect(container.read(playlistsProvider).single.items, isEmpty);

    await notifier.deletePlaylist(created.id);
    expect(container.read(playlistsProvider), isEmpty);
  });

  test('TmdbConfig falls back to built-in read-only API key', () {
    TmdbConfig.setUserApiKey('');
    TmdbConfig.setNuvioApiKey('');
    expect(TmdbConfig.apiKey, isNotEmpty);
    expect(TmdbConfig.usingUserApiKey, isFalse);
  });

  test('TmdbCast parses id and profileImageUrl', () {
    final cast = TmdbCast.fromJson(<String, dynamic>{
      'id': 1190668,
      'name': 'Timothée Chalamet',
      'character': 'Paul Atreides',
      'profile_path': '/dFxpwRpmzpVfP1zjluH68DeQhyj.jpg',
    });
    expect(cast.id, 1190668);
    expect(cast.name, 'Timothée Chalamet');
    expect(cast.character, 'Paul Atreides');
    expect(cast.profileImageUrl, contains('dFxpwRpmzpVfP1zjluH68DeQhyj.jpg'));
  });

  testWidgets('MovieCastList tap opens PersonDetailsScreen', (tester) async {
    final actor = TmdbCast(
      id: 1190668,
      name: 'Timothée Chalamet',
      character: 'Paul Atreides',
      profilePath: null,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MovieCastList(cast: [actor]),
          ),
        ),
      ),
    );

    expect(find.text('Timothée Chalamet'), findsOneWidget);
    await tester.tap(find.text('Timothée Chalamet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(PersonDetailsScreen), findsOneWidget);
  });

  test('NuvioTmdbService.tmdbIdForImdbId falls back to Cinemeta when TMDB fails', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final uri = options.uri.toString();
          if (uri.contains('api.themoviedb.org')) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
                error: 'Simulated TMDB block',
              ),
            );
            return;
          }
          if (uri.contains('v3-cinemeta.strem.io/meta/series/tt1190634.json')) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: jsonDecode('{"meta":{"id":"tt1190634","moviedb_id":76479}}'),
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 404,
              data: <String, dynamic>{},
            ),
          );
        },
      ),
    );

    final svc = NuvioTmdbService(dio, () => TmdbConfig.apiKey);
    final resolved = await svc.tmdbIdForImdbId('tt1190634', type: 'tv');
    expect(resolved, '76479');
  });
}
