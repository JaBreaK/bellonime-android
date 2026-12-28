import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../constants/app_constants.dart';
import '../../data/models/settings_models.dart';
import '../../presentation/features/anime/anime_batch_screen.dart';
import '../../presentation/features/anime/anime_detail_screen.dart';
import '../../presentation/features/anime/anime_watch_screen.dart';
import '../../presentation/features/home/home_screen.dart';
import '../../presentation/features/library/library_screen.dart';
import '../../presentation/features/manga/manga_detail_screen.dart';
import '../../presentation/features/manga/manga_reader_screen.dart';
import '../../presentation/features/portal/portal_screen.dart';
import '../../presentation/features/search/search_screen.dart';
import '../../presentation/features/settings/settings_screen.dart';
import '../../presentation/widgets/main_shell_screen.dart';
import '../../providers/app_providers.dart';
import '../theme/app_tokens.dart';

String _safeDecode(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

MediaSource _parseAnimeSource(String? raw) {
  final parsed = MediaSource.fromId(raw);
  if (parsed != null && parsed.isAnime) return parsed;
  return MediaSource.samehadaku;
}

CustomTransitionPage<T> _fadeSlidePage<T>({
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<T>(
    key: state.pageKey,
    child: child,
    transitionDuration: AppMotion.standard,
    reverseTransitionDuration: AppMotion.standard,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      // Reduced motion: tanpa slide, langsung tampil.
      if (AppMotion.reduced(context)) return child;
      final curved =
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

final rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  final startPage = ref.read(appSettingsProvider).startPage;
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: startPage == StartPage.home ? '/home' : '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const PortalScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellScreen(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (context, state) => const LibraryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/search',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final srcParam = state.uri.queryParameters['source'];
          final initialSource = MediaSource.fromId(srcParam);
          return _fadeSlidePage(
            state: state,
            child: SearchScreen(initialSource: initialSource),
          );
        },
      ),
      GoRoute(
        path: '/anime/:source/:id',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final source = _parseAnimeSource(state.pathParameters['source']);
          final animeId = _safeDecode(state.pathParameters['id']);
          final heroPoster = state.uri.queryParameters['poster'];
          final heroTitle = state.uri.queryParameters['title'];
          final heroTag = state.uri.queryParameters['hero'];
          return AnimeDetailScreen(
            source: source,
            animeId: animeId,
            initialPoster: heroPoster,
            initialTitle: heroTitle,
            heroTag: heroTag,
          );
        },
      ),
      GoRoute(
        path: '/watch/:source/:episodeId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final source = _parseAnimeSource(state.pathParameters['source']);
          final episodeId = _safeDecode(state.pathParameters['episodeId']);
          final poster = state.uri.queryParameters['poster'];
          return AnimeWatchScreen(
            source: source,
            episodeId: episodeId,
            fallbackPoster: poster,
          );
        },
      ),
      GoRoute(
        path: '/batch/:source/:batchId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final source = _parseAnimeSource(state.pathParameters['source']);
          final batchId = _safeDecode(state.pathParameters['batchId']);
          return AnimeBatchScreen(source: source, batchId: batchId);
        },
      ),
      GoRoute(
        path: '/manga/:id',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final mangaId = _safeDecode(state.pathParameters['id']);
          final heroPoster = state.uri.queryParameters['poster'];
          final heroTitle = state.uri.queryParameters['title'];
          final heroTag = state.uri.queryParameters['hero'];
          return MangaDetailScreen(
            mangaId: mangaId,
            initialPoster: heroPoster,
            initialTitle: heroTitle,
            heroTag: heroTag,
          );
        },
      ),
      GoRoute(
        path: '/read/:chapterId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final chapterId = _safeDecode(state.pathParameters['chapterId']);
          final mangaId = state.uri.queryParameters['mangaId'];
          final mangaTitle = state.uri.queryParameters['title'];
          final poster = state.uri.queryParameters['poster'];
          return MangaReaderScreen(
            chapterId: chapterId,
            initialMangaId: mangaId,
            initialMangaTitle: mangaTitle,
            initialPoster: poster,
          );
        },
      ),
    ],
  );
});

/// Helper builder path yang aman dengan URI encoding untuk seluruh rute.
class AppRoutes {
  AppRoutes._();

  static String _withQuery(String encodedPath, Map<String, String> q) {
    if (q.isEmpty) return encodedPath;
    return '$encodedPath?${Uri(queryParameters: q).query}';
  }

  static String animeDetail(
    MediaSource source,
    String animeId, {
    String? poster,
    String? title,
    String? heroTag,
  }) {
    final base = '/anime/${source.id}/${Uri.encodeComponent(animeId)}';
    final q = <String, String>{};
    if (poster != null && poster.isNotEmpty) q['poster'] = poster;
    if (title != null && title.isNotEmpty) q['title'] = title;
    if (heroTag != null && heroTag.isNotEmpty) q['hero'] = heroTag;
    return _withQuery(base, q);
  }

  static String animeWatch(
    MediaSource source,
    String episodeId, {
    String? poster,
  }) {
    final base = '/watch/${source.id}/${Uri.encodeComponent(episodeId)}';
    if (poster != null && poster.isNotEmpty) {
      return _withQuery(base, {'poster': poster});
    }
    return base;
  }

  static String animeBatch(MediaSource source, String batchId) =>
      '/batch/${source.id}/${Uri.encodeComponent(batchId)}';

  static String mangaDetail(
    String mangaId, {
    String? poster,
    String? title,
    String? heroTag,
  }) {
    final base = '/manga/${Uri.encodeComponent(mangaId)}';
    final q = <String, String>{};
    if (poster != null && poster.isNotEmpty) q['poster'] = poster;
    if (title != null && title.isNotEmpty) q['title'] = title;
    if (heroTag != null && heroTag.isNotEmpty) q['hero'] = heroTag;
    return _withQuery(base, q);
  }

  static String mangaRead(
    String chapterId, {
    String? mangaId,
    String? title,
    String? poster,
  }) {
    final base = '/read/${Uri.encodeComponent(chapterId)}';
    final q = <String, String>{};
    if (mangaId != null && mangaId.isNotEmpty) q['mangaId'] = mangaId;
    if (title != null && title.isNotEmpty) q['title'] = title;
    if (poster != null && poster.isNotEmpty) q['poster'] = poster;
    return _withQuery(base, q);
  }

  static String search({MediaSource? source}) {
    if (source == null) return '/search';
    return '/search?source=${source.id}';
  }
}
