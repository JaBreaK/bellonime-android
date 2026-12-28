import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_d2/icons_d2.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/library_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../data/repositories/library_repository.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/ambient_glow_header.dart';
import '../../widgets/bottom_floating_dock.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/genre_pill_strip.dart';
import '../../widgets/media_card.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/quick_media_sheet.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../../core/theme/app_tokens.dart';

class _FeedState {
  List<AnimeItem> animeItems = const [];
  List<MangaItem> mangaItems = const [];
  int page = 0;
  bool hasNext = false;
  bool loaded = false;
  bool loading = false;
  bool loadingMore = false;
  bool hasError = false;
  bool loadMoreError = false;
}

class _SourceState {
  _SourceState(this.source)
      : defaultTabId = AppConstants.tabsFor(source).first.id,
        activeTabId = AppConstants.tabsFor(source).first.id;

  final MediaSource source;
  final String defaultTabId;
  String activeTabId;
  String? activeGenreId;

  bool diskHydrated = false;
  bool bundleRevalidated = false;
  bool bundleLoading = false;

  bool carouselLoaded = false;
  bool carouselLoading = false;
  List<AnimeItem> animeCarousel = const [];
  List<MangaItem> mangaCarousel = const [];

  bool genresLoaded = false;
  bool genresLoading = false;
  List<GenreItem> animeGenres = const [];
  List<MangaTaxonomyItem> mangaGenres = const [];

  final Map<String, _FeedState> feeds = {};

  String get defaultFeedKey => 'tab:$defaultTabId';

  String get currentFeedKey =>
      activeGenreId != null ? 'genre:$activeGenreId' : 'tab:$activeTabId';

  _FeedState feedFor(String key) => feeds.putIfAbsent(key, _FeedState.new);
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  final Map<MediaSource, _SourceState> _cache = {
    for (final s in MediaSource.values) s: _SourceState(s),
  };
  final Map<String, CancelToken> _activeTokens = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    // Hidrasi instan 0ms dari disk SWR cache & genre bawaan sebelum frame pertama digambar.
    _hydrateSourceFromDisk(ref.read(activeSourceProvider));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _consumePendingGenre();
      _ensureSourceLoaded(ref.read(activeSourceProvider));
    });
  }

  /// Muat snapshot Beranda & genre secara sinkron (0ms) dari SharedPreferences / RAM.
  void _hydrateSourceFromDisk(MediaSource source) {
    final st = _cache[source]!;
    if (st.diskHydrated) return;
    st.diskHydrated = true;

    // 1) Genre tampil instan (RAM -> disk cache 7 hari -> bawaan) tanpa skeleton
    if (source.isManga) {
      st.mangaGenres = ref.read(mangaRepositoryProvider).getInstantGenres();
      st.genresLoaded = st.mangaGenres.isNotEmpty;
    } else {
      st.animeGenres =
          ref.read(animeRepositoryProvider).getInstantGenres(source);
      st.genresLoaded = st.animeGenres.isNotEmpty;
    }

    // 2) Snapshot Carousel + Feed default dari disk cache (SWR)
    final snap = ref.read(libraryRepositoryProvider).loadHomeSnapshot(source);
    if (snap == null) return;

    final defaultFeed = st.feedFor(st.defaultFeedKey);
    if (source.isManga) {
      if (snap.carouselManga.isNotEmpty && !st.carouselLoaded) {
        st.mangaCarousel = snap.carouselManga;
        st.carouselLoaded = true;
      }
      if (snap.feedManga.isNotEmpty && !defaultFeed.loaded) {
        defaultFeed.mangaItems = snap.feedManga;
        defaultFeed.page = 1;
        defaultFeed.hasNext = snap.feedHasNext;
        defaultFeed.loaded = true;
      }
    } else {
      if (snap.carouselAnime.isNotEmpty && !st.carouselLoaded) {
        st.animeCarousel = snap.carouselAnime;
        st.carouselLoaded = true;
      }
      if (snap.feedAnime.isNotEmpty && !defaultFeed.loaded) {
        defaultFeed.animeItems = snap.feedAnime;
        defaultFeed.page = 1;
        defaultFeed.hasNext = snap.feedHasNext;
        defaultFeed.loaded = true;
      }
    }
  }

  void _persistHomeSnapshot(MediaSource source) {
    final st = _cache[source]!;
    final defaultFeed = st.feedFor(st.defaultFeedKey);
    final snap = HomeDiskSnapshot(
      carouselAnime: source.isAnime ? st.animeCarousel : const [],
      carouselManga: source.isManga ? st.mangaCarousel : const [],
      feedAnime: source.isAnime ? defaultFeed.animeItems : const [],
      feedManga: source.isManga ? defaultFeed.mangaItems : const [],
      feedHasNext: defaultFeed.hasNext,
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (snap.hasAnyContent) {
      unawaited(
          ref.read(libraryRepositoryProvider).saveHomeSnapshot(source, snap));
    }
  }

  @override
  void dispose() {
    for (final t in _activeTokens.values) {
      t.cancel();
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 460) {
      final src = ref.read(activeSourceProvider);
      final st = _cache[src]!;
      final feed = st.feedFor(st.currentFeedKey);
      if (feed.loaded &&
          feed.hasNext &&
          !feed.loading &&
          !feed.loadingMore &&
          !feed.loadMoreError) {
        _loadFeed(src, st.currentFeedKey, refresh: false);
      }
    }
  }

  void _consumePendingGenre() {
    final pending = ref.read(pendingGenreFilterProvider);
    if (pending == null) return;
    ref.read(pendingGenreFilterProvider.notifier).state = null;
    ref.read(activeSourceProvider.notifier).setSource(pending.source);
    final st = _cache[pending.source]!;
    _hydrateSourceFromDisk(pending.source);
    setState(() {
      st.activeGenreId = pending.genreId;
    });
    _ensureSourceLoaded(pending.source);
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _ensureSourceLoaded(MediaSource source) {
    _hydrateSourceFromDisk(source);
    final st = _cache[source]!;
    final key = st.currentFeedKey;
    final feed = st.feedFor(key);

    if (source.isAnime) {
      // Prioritaskan 100% Home Bundle (GET /) agar konten utama tampil secepat mungkin,
      // baru refresh daftar genre di latar belakang setelah bundle selesai (pil genre sudah instan dari default/disk).
      if (!st.bundleRevalidated && !st.bundleLoading) {
        unawaited(
          _loadAnimeHomeBundle(source, forceRefresh: false).whenComplete(() {
            if (mounted && !st.genresLoading) {
              unawaited(_loadGenres(source, silent: st.genresLoaded));
            }
          }),
        );
      } else if (!st.genresLoading) {
        unawaited(_loadGenres(source, silent: st.genresLoaded));
      }
      if (key != st.defaultFeedKey && !feed.loaded && !feed.loading) {
        unawaited(_loadFeed(source, key, refresh: true));
      }
    } else {
      if (!st.genresLoading) {
        unawaited(_loadGenres(source, silent: st.genresLoaded));
      }
      if (!st.bundleRevalidated) {
        if (!st.carouselLoading) {
          unawaited(_loadCarousel(source, silent: st.carouselLoaded));
        }
        final defFeed = st.feedFor(st.defaultFeedKey);
        if (!defFeed.loading) {
          unawaited(
            _loadFeed(
              source,
              st.defaultFeedKey,
              refresh: true,
              silent: defFeed.loaded,
            ),
          );
        }
      }
      if (key != st.defaultFeedKey && !feed.loaded && !feed.loading) {
        unawaited(_loadFeed(source, key, refresh: true));
      }
    }
  }

  /// Muat Carousel + Feed utama anime dalam **1 request `GET /`** tunggal (SWR tanpa flash skeleton).
  Future<void> _loadAnimeHomeBundle(
    MediaSource source, {
    required bool forceRefresh,
  }) async {
    final st = _cache[source]!;
    final defaultFeed = st.feedFor(st.defaultFeedKey);
    final hasCachedCarousel = st.animeCarousel.isNotEmpty;
    final hasCachedFeed = defaultFeed.animeItems.isNotEmpty;

    st.bundleLoading = true;
    if (!hasCachedCarousel || !hasCachedFeed) {
      setState(() {
        if (!hasCachedCarousel) st.carouselLoading = true;
        if (!hasCachedFeed) {
          defaultFeed.loading = true;
          defaultFeed.hasError = false;
        }
      });
    }

    final bundle = await ref.read(animeRepositoryProvider).fetchHomeBundle(
          source,
          forceRefresh: forceRefresh,
        );
    st.bundleLoading = false;
    if (!mounted) return;

    if (bundle == null) {
      setState(() {
        st.carouselLoading = false;
        defaultFeed.loading = false;
        if (defaultFeed.animeItems.isEmpty) {
          defaultFeed.hasError = true;
        }
      });
      return;
    }

    setState(() {
      st.bundleRevalidated = true;
      if (bundle.carousel.isNotEmpty) {
        st.animeCarousel = bundle.carousel;
        st.carouselLoaded = true;
      }
      st.carouselLoading = false;

      if (bundle.defaultFeed.items.isNotEmpty) {
        defaultFeed.animeItems = bundle.defaultFeed.items;
        defaultFeed.page = 1;
        defaultFeed.hasNext = bundle.defaultFeed.hasNext;
        defaultFeed.loaded = true;
        defaultFeed.hasError = false;
      } else if (defaultFeed.animeItems.isEmpty) {
        defaultFeed.loaded = true;
      }
      defaultFeed.loading = false;
      defaultFeed.loadMoreError = false;
    });

    _persistHomeSnapshot(source);
  }

  Future<void> _loadCarousel(
    MediaSource source, {
    bool silent = false,
    bool forceRefresh = false,
  }) async {
    final st = _cache[source]!;
    if (!silent) {
      setState(() => st.carouselLoading = true);
    } else {
      st.carouselLoading = true;
    }

    if (source.isManga) {
      final items = await ref
          .read(mangaRepositoryProvider)
          .fetchHomeHero(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        if (items.isNotEmpty) {
          st.mangaCarousel = items;
          st.carouselLoaded = true;
        }
        st.carouselLoading = false;
      });
      if (items.isNotEmpty) _persistHomeSnapshot(source);
    } else {
      final items = await ref
          .read(animeRepositoryProvider)
          .fetchHomeCarousel(source, forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        if (items.isNotEmpty) {
          st.animeCarousel = items;
          st.carouselLoaded = true;
        }
        st.carouselLoading = false;
      });
      if (items.isNotEmpty) _persistHomeSnapshot(source);
    }
  }

  Future<void> _loadGenres(
    MediaSource source, {
    bool silent = false,
    bool forceRefresh = false,
  }) async {
    final st = _cache[source]!;
    if (st.genresLoading) return;
    if (!silent) {
      setState(() => st.genresLoading = true);
    } else {
      st.genresLoading = true;
    }

    if (source.isManga) {
      final items = await ref
          .read(mangaRepositoryProvider)
          .fetchGenres(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        if (items.isNotEmpty) {
          st.mangaGenres = items;
          st.genresLoaded = true;
        }
        st.genresLoading = false;
      });
    } else {
      final items = await ref
          .read(animeRepositoryProvider)
          .fetchGenres(source, forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        if (items.isNotEmpty) {
          st.animeGenres = items;
          st.genresLoaded = true;
        }
        st.genresLoading = false;
      });
    }
  }

  Future<void> _loadFeed(
    MediaSource source,
    String feedKey, {
    required bool refresh,
    bool silent = false,
    bool forceRefresh = false,
  }) async {
    final st = _cache[source]!;
    final feed = st.feedFor(feedKey);
    final tokenKey = '${source.id}::$feedKey';

    if (refresh) {
      _activeTokens[tokenKey]?.cancel();
    }
    final token = CancelToken();
    _activeTokens[tokenKey] = token;

    final targetPage = refresh ? 1 : feed.page + 1;
    if (!silent) {
      setState(() {
        if (refresh) {
          feed.loading = true;
          feed.hasError = false;
          feed.loadMoreError = false;
        } else {
          feed.loadingMore = true;
          feed.loadMoreError = false;
        }
      });
    } else if (refresh) {
      feed.loading = true;
    }

    final isGenre = feedKey.startsWith('genre:');
    final idValue = isGenre ? feedKey.substring(6) : feedKey.substring(4);

    if (source.isManga) {
      final tab = AppConstants.belloreaperTabs.firstWhere(
        (t) => t.id == idValue,
        orElse: () => AppConstants.belloreaperTabs.first,
      );
      final res = await ref.read(mangaRepositoryProvider).fetchMangaList(
            page: targetPage,
            pageSize: AppConstants.mangaPageSize,
            typeFilter: isGenre ? null : tab.typeFilter,
            formatFilter: isGenre ? null : tab.formatFilter,
            genreSlug: isGenre ? idValue : null,
            cancelToken: token,
            forceRefresh: forceRefresh,
          );
      if (!mounted || token.isCancelled) return;

      if (res == null) {
        setState(() {
          feed.loading = false;
          feed.loadingMore = false;
          if (refresh) {
            if (feed.mangaItems.isEmpty) feed.hasError = true;
          } else {
            feed.loadMoreError = true;
          }
        });
        return;
      }

      setState(() {
        if (refresh) {
          feed.mangaItems = res.items;
        } else {
          final seen = feed.mangaItems.map((e) => e.mangaId).toSet();
          feed.mangaItems = [
            ...feed.mangaItems,
            ...res.items.where((e) => seen.add(e.mangaId)),
          ];
        }
        feed.page = targetPage;
        feed.hasNext = res.hasNext;
        feed.loaded = true;
        feed.loading = false;
        feed.loadingMore = false;
        feed.hasError = false;
        feed.loadMoreError = false;
      });
      if (refresh && feedKey == st.defaultFeedKey && res.items.isNotEmpty) {
        st.bundleRevalidated = true;
        _persistHomeSnapshot(source);
      }
    } else {
      final endpoint = isGenre
          ? 'genres/${Uri.encodeComponent(idValue)}'
          : AppConstants.tabsFor(source)
                  .firstWhere(
                    (t) => t.id == idValue,
                    orElse: () => AppConstants.tabsFor(source).first,
                  )
                  .endpoint ??
              idValue;

      final res = await ref.read(animeRepositoryProvider).fetchPaginated(
            source,
            endpoint,
            page: targetPage,
            cancelToken: token,
            forceRefresh: forceRefresh,
          );
      if (!mounted || token.isCancelled) return;

      if (res == null) {
        setState(() {
          feed.loading = false;
          feed.loadingMore = false;
          if (refresh) {
            if (feed.animeItems.isEmpty) feed.hasError = true;
          } else {
            feed.loadMoreError = true;
          }
        });
        return;
      }

      setState(() {
        if (refresh) {
          feed.animeItems = res.items;
        } else {
          final seen = feed.animeItems.map((e) => e.targetId).toSet();
          feed.animeItems = [
            ...feed.animeItems,
            ...res.items.where((e) => seen.add(e.targetId)),
          ];
        }
        feed.page = targetPage;
        feed.hasNext = res.hasNext;
        feed.loaded = true;
        feed.loading = false;
        feed.loadingMore = false;
        feed.hasError = false;
        feed.loadMoreError = false;
      });
      if (refresh && feedKey == st.defaultFeedKey && res.items.isNotEmpty) {
        _persistHomeSnapshot(source);
      }
    }
  }

  Future<void> _handleRefresh(MediaSource source) async {
    final st = _cache[source]!;
    if (source.isAnime) {
      final futures = <Future<void>>[
        _loadAnimeHomeBundle(source, forceRefresh: true),
      ];
      if (st.currentFeedKey != st.defaultFeedKey) {
        futures.add(
          _loadFeed(
            source,
            st.currentFeedKey,
            refresh: true,
            forceRefresh: true,
          ),
        );
      }
      await Future.wait(futures);
      return;
    }

    await Future.wait([
      _loadCarousel(source, silent: st.carouselLoaded, forceRefresh: true),
      _loadFeed(
        source,
        st.currentFeedKey,
        refresh: true,
        silent: st.feedFor(st.currentFeedKey).loaded,
        forceRefresh: true,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<MediaSource>(activeSourceProvider, (prev, next) {
      if (prev != next) {
        setState(() {
          _hydrateSourceFromDisk(next);
        });
        _ensureSourceLoaded(next);
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      }
    });
    ref.listen<int>(connectivityRestoredProvider, (_, __) {
      final src = ref.read(activeSourceProvider);
      final st = _cache[src]!;
      final feed = st.feedFor(st.currentFeedKey);
      if (src.isAnime &&
          (!st.bundleRevalidated ||
              feed.hasError ||
              (!st.carouselLoaded && !st.carouselLoading))) {
        unawaited(_loadAnimeHomeBundle(src, forceRefresh: false));
      } else {
        if (feed.hasError || (!feed.loaded && !feed.loading)) {
          _loadFeed(src, st.currentFeedKey, refresh: true);
        }
        if (!st.carouselLoaded && !st.carouselLoading) {
          _loadCarousel(src);
        }
      }
      if (!st.genresLoaded && !st.genresLoading) {
        _loadGenres(src);
      }
    });

    ref.listen<int>(homeScrollToTopProvider, (_, __) {
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.animateTo(
          0,
          duration: AppMotion.of(context, AppMotion.slow),
          curve: Curves.easeOutCubic,
        );
      }
    });

    ref.listen<({MediaSource source, String genreId})?>(
      pendingGenreFilterProvider,
      (_, next) {
        if (next != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _consumePendingGenre();
          });
        }
      },
    );

    final source = ref.watch(activeSourceProvider);
    final settings = ref.watch(appSettingsProvider);
    final history = ref.watch(historyProvider);
    final dismissedKey = ref.watch(dismissedResumeKeyProvider);
    final unreadNotifCount = ref.watch(unreadNotificationsCountProvider);
    final st = _cache[source]!;
    final feedKey = st.currentFeedKey;
    final feed = st.feedFor(feedKey);
    final tabs = AppConstants.tabsFor(source);
    final width = MediaQuery.sizeOf(context).width;
    final cols = settings.gridDensity.resolveColumns(width);
    final gridAspectRatio = mediaCardGridAspectRatio(
      cellWidth: mediaCardGridCellWidth(width, cols),
      textScaler: MediaQuery.textScalerOf(context),
    );
    // Carousel: tinggi mengikuti skala teks agar judul 2 baris + meta muat.
    final carouselHeight = mediaCardHeight(
      132,
      MediaQuery.textScalerOf(context),
    );
    final effectiveCarouselHeight =
        carouselHeight > 234 ? carouselHeight : 234.0;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    HistoryItem? sourceResume;
    for (final h in history) {
      if (h.source == source) {
        final key = '${h.source.id}::${h.entryId}';
        if (key != dismissedKey) {
          sourceResume = h;
        }
        break;
      }
    }

    final genrePills = source.isManga
        ? st.mangaGenres
            .map((g) => GenrePillItem(id: g.slug, label: g.name))
            .toList()
        : st.animeGenres
            .map((g) => GenrePillItem(id: g.genreId, label: g.title))
            .toList();

    final hasCarousel = source.isManga
        ? st.mangaCarousel.isNotEmpty
        : st.animeCarousel.isNotEmpty;
    final showCarouselSkeleton = st.carouselLoading && !st.carouselLoaded;
    final itemCount =
        source.isManga ? feed.mangaItems.length : feed.animeItems.length;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AmbientGlowHeader(
              accentColor: source.accentColor,
              enabled: settings.ambientGlowEnabled,
              height: 250,
              intensity: 0.11,
            ),
          ),
          RefreshIndicator(
            color: Colors.white,
            backgroundColor: AppColors.surfaceElevated,
            edgeOffset: MediaQuery.paddingOf(context).top + 54,
            onRefresh: () => _handleRefresh(source),
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // Top bar bersih tanpa duplikasi tombol Cari (sudah ada di floating dock)
                SliverAppBar(
                  floating: true,
                  snap: true,
                  pinned: false,
                  automaticallyImplyLeading: false,
                  backgroundColor:
                      AppColors.bg.withValues(alpha: AppAlpha.scrim),
                  surfaceTintColor: Colors.transparent,
                  toolbarHeight: 58,
                  titleSpacing: 16,
                  title: Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          AppHaptics.selection();
                          context.go('/');
                        },
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.chip),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.asset(
                            'assets/images/mascot.png',
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        source.label,
                        style: AppType.titleLg.copyWith(
                            color: AppColors.textPrimary, letterSpacing: -0.35),
                      ),
                      const Spacer(),
                      Text(
                        source.subtitle,
                        style:
                            AppType.caption.copyWith(color: AppColors.textDim),
                      ),
                      const SizedBox(width: 10),
                      HomeNotificationButton(
                        unreadCount: unreadNotifCount,
                        onTap: () => showNotificationsSheet(context, ref),
                      ),
                    ],
                  ),
                ),

                // Top Trending Carousel — tanpa heading agar bersih & fokus ke poster
                if (showCarouselSkeleton || hasCarousel)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: 6,
                        bottom: sourceResume != null ? 14 : 18,
                      ),
                      child: SizedBox(
                        height: effectiveCarouselHeight,
                        child: AnimatedSwitcher(
                          duration: AppMotion.of(context, AppMotion.standard),
                          child: showCarouselSkeleton
                              ? ListView.separated(
                                  key: ValueKey('skel-${source.id}'),
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16),
                                  itemCount: 5,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 11),
                                  itemBuilder: (_, __) =>
                                      const MediaCardSkeleton(width: 132),
                                )
                              : ListView.separated(
                                  key: ValueKey('car-${source.id}'),
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16),
                                  itemCount: source.isManga
                                      ? st.mangaCarousel.length
                                      : st.animeCarousel.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 11),
                                  itemBuilder: (context, index) {
                                    if (source.isManga) {
                                      final m = st.mangaCarousel[index];
                                      final hero =
                                          'hero-manga-${m.mangaId}-$index';
                                      return MediaCard(
                                        width: 132,
                                        memCacheWidth: 340,
                                        title: m.title,
                                        posterUrl: m.coverUrl,
                                        heroTag: hero,
                                        topLeftBadge: m.hasExplicitFormat
                                            ? m.format
                                            : '#${index + 1}',
                                        topRightScore: m.formattedRate,
                                        metaLine: m.latestChapterNumber != null
                                            ? 'Ch. ${m.latestChapterNumber}'
                                            : m.releaseYear,
                                        onTap: () => context.push(
                                          AppRoutes.mangaDetail(
                                            m.mangaId,
                                            poster: m.coverUrl,
                                            title: m.title,
                                            heroTag: hero,
                                          ),
                                        ),
                                        onLongPress: () => showQuickMediaSheet(
                                          context,
                                          ref,
                                          mediaId: m.mangaId,
                                          title: m.title,
                                          poster: m.coverUrl,
                                          source: MediaSource.belloreaper,
                                          score: m.formattedRate,
                                          subtitle: m.latestChapterNumber !=
                                                  null
                                              ? 'Ch. ${m.latestChapterNumber}'
                                              : m.releaseYear,
                                          onOpenDetail: () => context.push(
                                            AppRoutes.mangaDetail(
                                              m.mangaId,
                                              poster: m.coverUrl,
                                              title: m.title,
                                              heroTag: hero,
                                            ),
                                          ),
                                        ),
                                      );
                                    }
                                    final a = st.animeCarousel[index];
                                    final hero =
                                        'hero-${source.id}-${a.animeId}-$index';
                                    final ep = cleanEpisodeBadge(a.episodes);
                                    final badge =
                                        (source == MediaSource.samehadaku ||
                                                source == MediaSource.sokuja)
                                            ? '#${a.rank ?? (index + 1)}'
                                            : (ep.isNotEmpty ? 'EP $ep' : null);
                                    return MediaCard(
                                      width: 132,
                                      memCacheWidth: 340,
                                      title: a.title,
                                      posterUrl: a.poster,
                                      heroTag: a.isEpisodeLink ? null : hero,
                                      topLeftBadge: badge,
                                      topRightScore: a.score,
                                      metaLine: a.releasedOn?.isNotEmpty == true
                                          ? a.releasedOn
                                          : a.type,
                                      onTap: () =>
                                          _openAnimeItem(source, a, hero),
                                      onLongPress: a.isEpisodeLink ||
                                              a.isBatchLink
                                          ? null
                                          : () => showQuickMediaSheet(
                                                context,
                                                ref,
                                                mediaId: a.animeId,
                                                title: a.title,
                                                poster: a.poster,
                                                source: source,
                                                score: a.score,
                                                subtitle:
                                                    a.releasedOn?.isNotEmpty ==
                                                            true
                                                        ? a.releasedOn
                                                        : a.type,
                                                onOpenDetail: () =>
                                                    _openAnimeItem(
                                                        source, a, hero),
                                              ),
                                    );
                                  },
                                ),
                        ),
                      ),
                    ),
                  ),

                // Mini strip "Lanjut" khusus riwayat terakhir dari sumber aktif
                if (sourceResume != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Builder(
                        builder: (_) {
                          final r = sourceResume!;
                          return _MiniResumeBanner(
                            item: r,
                            onTap: () {
                              AppHaptics.light();
                              if (r.source.isManga) {
                                context.push(
                                  AppRoutes.mangaRead(
                                    r.entryId,
                                    mangaId: r.seriesId,
                                    title: r.seriesTitle,
                                    poster: r.poster,
                                  ),
                                );
                              } else {
                                context.push(
                                  AppRoutes.animeWatch(r.source, r.entryId,
                                      poster: r.poster),
                                );
                              }
                            },
                            onDismiss: () {
                              AppHaptics.selection();
                              ref
                                  .read(dismissedResumeKeyProvider.notifier)
                                  .state = '${r.source.id}::${r.entryId}';
                            },
                          );
                        },
                      ),
                    ),
                  ),

                // Segmented 1-line tab bar
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: SegmentedTabBar(
                      activeId: st.activeGenreId != null ? '' : st.activeTabId,
                      items: tabs
                          .map(
                            (t) => SegmentedTabItem(
                              id: t.id,
                              label: t.label,
                            ),
                          )
                          .toList(),
                      onChanged: (tabId) {
                        final target = st.feedFor('tab:$tabId');
                        if (!target.loaded && source.isAnime) {
                          final endpoint = AppConstants.tabsFor(source)
                                  .firstWhere(
                                    (t) => t.id == tabId,
                                    orElse: () =>
                                        AppConstants.tabsFor(source).first,
                                  )
                                  .endpoint ??
                              tabId;
                          final instant = ref
                              .read(animeRepositoryProvider)
                              .peekPaginated(source, endpoint, page: 1);
                          if (instant != null && instant.items.isNotEmpty) {
                            target.animeItems = instant.items;
                            target.page = 1;
                            target.hasNext = instant.hasNext;
                            target.loaded = true;
                            target.hasError = false;
                          }
                        }
                        setState(() {
                          st.activeTabId = tabId;
                          st.activeGenreId = null;
                        });
                        if (!target.loaded && !target.loading) {
                          _loadFeed(source, 'tab:$tabId', refresh: true);
                        }
                      },
                    ),
                  ),
                ),

                // Genre Pill Strip (populer di depan)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: GenrePillStrip(
                      items: genrePills,
                      activeId: st.activeGenreId,
                      loading: st.genresLoading && !st.genresLoaded,
                      onSelected: (genreId) {
                        setState(() {
                          st.activeGenreId = genreId;
                        });
                        final nextKey = st.currentFeedKey;
                        final target = st.feedFor(nextKey);
                        if (!target.loaded && !target.loading) {
                          _loadFeed(source, nextKey, refresh: true);
                        }
                      },
                    ),
                  ),
                ),

                // Feed Grid / States
                if (feed.loading && itemCount == 0)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        16, 0, 16, bottomInset + kDockClearance),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: gridAspectRatio,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (_, __) => const MediaCardSkeleton(),
                        childCount: cols * 4,
                      ),
                    ),
                  )
                else if (feed.hasError && itemCount == 0)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding:
                          EdgeInsets.only(bottom: bottomInset + kDockClearance),
                      child: ErrorStateView(
                        title: 'Gagal memuat ${source.label}',
                        message:
                            'Server sedang sibuk atau koneksi internet terputus.',
                        onAction: () {
                          if (source.isAnime && feedKey == st.defaultFeedKey) {
                            _loadAnimeHomeBundle(source, forceRefresh: true);
                          } else {
                            _loadFeed(source, feedKey,
                                refresh: true, forceRefresh: true);
                          }
                        },
                      ),
                    ),
                  )
                else if (feed.loaded && itemCount == 0)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding:
                          EdgeInsets.only(bottom: bottomInset + kDockClearance),
                      child: ErrorStateView(
                        solarIcon: SolarIcons.inboxLinear,
                        title: 'Belum ada konten',
                        message: st.activeGenreId != null
                            ? 'Tidak ada judul ditemukan untuk genre ini.'
                            : 'Daftar masih kosong saat ini.',
                        actionLabel: st.activeGenreId != null
                            ? 'Reset genre'
                            : 'Muat ulang',
                        onAction: () {
                          if (st.activeGenreId != null) {
                            setState(() => st.activeGenreId = null);
                            final k = st.currentFeedKey;
                            if (!st.feedFor(k).loaded) {
                              _loadFeed(source, k, refresh: true);
                            }
                          } else {
                            _loadFeed(source, feedKey, refresh: true);
                          }
                        },
                      ),
                    ),
                  )
                else ...[
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: gridAspectRatio,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          if (source.isManga) {
                            final m = feed.mangaItems[index];
                            final hero = 'grid-manga-$feedKey-${m.mangaId}';
                            return MediaCard(
                              title: m.title,
                              posterUrl: m.coverUrl,
                              heroTag: hero,
                              topLeftBadge: m.format,
                              topRightScore: m.formattedRate,
                              metaLine: m.latestChapterNumber != null
                                  ? 'Ch. ${m.latestChapterNumber}'
                                  : m.releaseYear,
                              onTap: () => context.push(
                                AppRoutes.mangaDetail(
                                  m.mangaId,
                                  poster: m.coverUrl,
                                  title: m.title,
                                  heroTag: hero,
                                ),
                              ),
                              onLongPress: () => showQuickMediaSheet(
                                context,
                                ref,
                                mediaId: m.mangaId,
                                title: m.title,
                                poster: m.coverUrl,
                                source: MediaSource.belloreaper,
                                score: m.formattedRate,
                                subtitle: m.latestChapterNumber != null
                                    ? 'Ch. ${m.latestChapterNumber}'
                                    : m.releaseYear,
                                onOpenDetail: () => context.push(
                                  AppRoutes.mangaDetail(
                                    m.mangaId,
                                    poster: m.coverUrl,
                                    title: m.title,
                                    heroTag: hero,
                                  ),
                                ),
                              ),
                            );
                          }
                          final a = feed.animeItems[index];
                          final hero =
                              'grid-${source.id}-$feedKey-${a.animeId}';
                          return MediaCard(
                            title: a.title,
                            posterUrl: a.poster,
                            heroTag: (a.isEpisodeLink || a.isBatchLink)
                                ? null
                                : hero,
                            topLeftBadge: a.topLeftBadgeLabel,
                            topRightScore: a.score,
                            metaLine: a.releasedOn?.isNotEmpty == true
                                ? a.releasedOn
                                : a.status,
                            onTap: () => _openAnimeItem(source, a, hero),
                            onLongPress: (a.isEpisodeLink || a.isBatchLink)
                                ? null
                                : () => showQuickMediaSheet(
                                      context,
                                      ref,
                                      mediaId: a.animeId,
                                      title: a.title,
                                      poster: a.poster,
                                      source: source,
                                      score: a.score,
                                      subtitle: a.releasedOn?.isNotEmpty == true
                                          ? a.releasedOn
                                          : a.status,
                                      onOpenDetail: () =>
                                          _openAnimeItem(source, a, hero),
                                    ),
                          );
                        },
                        childCount: itemCount,
                      ),
                    ),
                  ),

                  // Infinite scroll footer / retry
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                          16, 20, 16, bottomInset + kDockClearance),
                      child: Center(
                        child: feed.loadingMore
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : feed.loadMoreError
                                ? OutlinedButton.icon(
                                    onPressed: () => _loadFeed(source, feedKey,
                                        refresh: false),
                                    icon: const SolarIcon(
                                        SolarIcons.refreshLinear,
                                        size: 16),
                                    label:
                                        const Text('Gagal memuat · Coba lagi'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: BorderSide(
                                          color: AppColors.borderMedium),
                                      shape: const StadiumBorder(),
                                    ),
                                  )
                                : feed.hasNext
                                    ? OutlinedButton(
                                        onPressed: () => _loadFeed(
                                            source, feedKey,
                                            refresh: false),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor:
                                              AppColors.textSecondary,
                                          side: BorderSide(
                                              color: AppColors.borderSubtle),
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 10,
                                          ),
                                        ),
                                        child: const Text(
                                          'Muat lebih banyak',
                                          style: TextStyle(
                                              fontSize: AppType.bodySize),
                                        ),
                                      )
                                    : const Text(
                                        'Sudah di akhir daftar',
                                        style: TextStyle(
                                          color: AppColors.textDim,
                                          fontSize: AppType.captionSize,
                                        ),
                                      ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openAnimeItem(MediaSource source, AnimeItem item, String heroTag) {
    if (item.isBatchLink) {
      context.push(AppRoutes.animeBatch(source, item.animeId));
    } else if (item.isEpisodeLink) {
      context.push(
        AppRoutes.animeWatch(source, item.targetId, poster: item.poster),
      );
    } else {
      context.push(
        AppRoutes.animeDetail(
          source,
          item.animeId,
          poster: item.poster,
          title: item.title,
          heroTag: heroTag,
        ),
      );
    }
  }
}

class _MiniResumeBanner extends StatelessWidget {
  const _MiniResumeBanner({
    required this.item,
    required this.onTap,
    required this.onDismiss,
  });

  final HistoryItem item;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final hasPage = item.source.isManga &&
        item.lastPageIndex != null &&
        item.totalPages != null &&
        item.totalPages! > 0;
    final curPage =
        hasPage ? (item.lastPageIndex! + 1).clamp(1, item.totalPages!) : 0;
    final hasVideoPos = item.hasResumableVideoProgress;
    final videoRatio = item.videoProgressRatio;
    final showProgressBar = hasPage || (videoRatio != null && videoRatio > 0);
    final barValue = hasPage
        ? (curPage / item.totalPages!).clamp(0.0, 1.0)
        : (videoRatio ?? 0.0);
    final meta = hasPage
        ? '${item.entryTitle} · Hal. $curPage/${item.totalPages}'
        : (hasVideoPos
            ? '${item.entryTitle} · ${formatDurationTimestamp(item.lastPositionSeconds!)}'
            : item.entryTitle);

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 4, 8),
                child: Row(
                  children: [
                    PosterImage(
                      url: item.poster,
                      width: 34,
                      height: 46,
                      memCacheWidth: 120,
                      borderRadius: BorderRadius.circular(AppRadius.chip),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                item.source.isManga
                                    ? 'Lanjut baca'
                                    : 'Lanjut nonton',
                                style: AppType.micro
                                    .copyWith(color: AppColors.textMuted),
                              ),
                              if (meta.isNotEmpty) ...[
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    '· $meta',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textDim,
                                      fontSize: AppType.microSize,
                                      fontFeatures: kTabularFigures,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.seriesTitle.isNotEmpty
                                ? item.seriesTitle
                                : item.entryTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.bodyStrong
                                .copyWith(color: AppColors.textPrimary),
                          ),
                        ],
                      ),
                    ),
                    const SolarIcon(
                      SolarIcons.playLinear,
                      size: 19,
                      color: AppColors.textSecondary,
                    ),
                    IconButton(
                      onPressed: onDismiss,
                      icon: const SolarIcon(SolarIcons.closeLinear, size: 15),
                      color: AppColors.textDim,
                      tooltip: 'Sembunyikan',
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
              if (showProgressBar)
                SizedBox(
                  height: 2,
                  width: double.infinity,
                  child: LinearProgressIndicator(
                    value: barValue,
                    backgroundColor:
                        Colors.white.withValues(alpha: AppAlpha.faint),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      item.source.accentColor.withValues(alpha: AppAlpha.scrim),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeNotificationButton extends StatelessWidget {
  const HomeNotificationButton({
    super.key,
    required this.unreadCount,
    required this.onTap,
  });

  final int unreadCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badgeText = unreadCount > 9 ? '9+' : '$unreadCount';
    return Semantics(
      button: true,
      label: unreadCount > 0
          ? 'Notifikasi, $unreadCount belum dibaca'
          : 'Notifikasi',
      child: ExcludeSemantics(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.card),
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(AppRadius.card),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(
                      color: unreadCount > 0
                          ? AppColors.borderStrong
                          : AppColors.borderSubtle,
                    ),
                  ),
                  child: SolarIcon(
                    unreadCount > 0
                        ? SolarIcons.bellBold
                        : SolarIcons.bellLinear,
                    size: 18,
                    color: unreadCount > 0
                        ? Colors.white
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            if (unreadCount > 0)
              Positioned(
                top: -4,
                right: -4,
                child: IgnorePointer(
                  child: Container(
                    constraints:
                        const BoxConstraints(minWidth: 16, minHeight: 16),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(color: AppColors.bg, width: 1.5),
                    ),
                    child: Text(
                      badgeText,
                      style: AppType.micro.copyWith(
                          color: AppColors.bgDeep,
                          height: 1.1,
                          fontFeatures: kTabularFigures),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
