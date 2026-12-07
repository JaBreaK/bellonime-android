import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/bottom_floating_dock.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/genre_pill_strip.dart';
import '../../widgets/media_card.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';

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
      : activeTabId = AppConstants.tabsFor(source).first.id;

  final MediaSource source;
  String activeTabId;
  String? activeGenreId;

  bool carouselLoaded = false;
  bool carouselLoading = false;
  List<AnimeItem> animeCarousel = const [];
  List<MangaItem> mangaCarousel = const [];

  bool genresLoaded = false;
  bool genresLoading = false;
  List<GenreItem> animeGenres = const [];
  List<MangaTaxonomyItem> mangaGenres = const [];

  final Map<String, _FeedState> feeds = {};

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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _consumePendingGenre();
      _ensureSourceLoaded(ref.read(activeSourceProvider));
    });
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
      if (feed.loaded && feed.hasNext && !feed.loading && !feed.loadingMore && !feed.loadMoreError) {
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
    setState(() {
      st.activeGenreId = pending.genreId;
    });
    _ensureSourceLoaded(pending.source);
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _ensureSourceLoaded(MediaSource source) {
    final st = _cache[source]!;
    if (!st.carouselLoaded && !st.carouselLoading) {
      _loadCarousel(source);
    }
    if (!st.genresLoaded && !st.genresLoading) {
      _loadGenres(source);
    }
    final key = st.currentFeedKey;
    final feed = st.feedFor(key);
    if (!feed.loaded && !feed.loading) {
      _loadFeed(source, key, refresh: true);
    }
  }

  Future<void> _loadCarousel(MediaSource source) async {
    final st = _cache[source]!;
    setState(() => st.carouselLoading = true);

    if (source.isManga) {
      final items = await ref.read(mangaRepositoryProvider).fetchHomeHero();
      if (!mounted) return;
      setState(() {
        st.mangaCarousel = items;
        st.carouselLoaded = true;
        st.carouselLoading = false;
      });
    } else {
      final items = await ref.read(animeRepositoryProvider).fetchHomeCarousel(source);
      if (!mounted) return;
      setState(() {
        st.animeCarousel = items;
        st.carouselLoaded = true;
        st.carouselLoading = false;
      });
    }
  }

  Future<void> _loadGenres(MediaSource source) async {
    final st = _cache[source]!;
    setState(() => st.genresLoading = true);

    if (source.isManga) {
      final items = await ref.read(mangaRepositoryProvider).fetchGenres();
      if (!mounted) return;
      setState(() {
        st.mangaGenres = items;
        st.genresLoaded = true;
        st.genresLoading = false;
      });
    } else {
      final items = await ref.read(animeRepositoryProvider).fetchGenres(source);
      if (!mounted) return;
      setState(() {
        st.animeGenres = items;
        st.genresLoaded = true;
        st.genresLoading = false;
      });
    }
  }

  Future<void> _loadFeed(
    MediaSource source,
    String feedKey, {
    required bool refresh,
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
          );
      if (!mounted || token.isCancelled) return;

      if (res == null) {
        setState(() {
          feed.loading = false;
          feed.loadingMore = false;
          if (refresh) {
            feed.hasError = true;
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
          );
      if (!mounted || token.isCancelled) return;

      if (res == null) {
        setState(() {
          feed.loading = false;
          feed.loadingMore = false;
          if (refresh) {
            feed.hasError = true;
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
    }
  }

  Future<void> _handleRefresh(MediaSource source) async {
    final st = _cache[source]!;
    await Future.wait([
      _loadCarousel(source),
      _loadGenres(source),
      _loadFeed(source, st.currentFeedKey, refresh: true),
    ]);
  }

  int _columnCount(double width) {
    if (width >= 900) return 5;
    if (width >= 640) return 4;
    if (width >= 420) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<MediaSource>(activeSourceProvider, (prev, next) {
      if (prev != next) {
        _ensureSourceLoaded(next);
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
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
    final st = _cache[source]!;
    final feedKey = st.currentFeedKey;
    final feed = st.feedFor(feedKey);
    final tabs = AppConstants.tabsFor(source);
    final width = MediaQuery.sizeOf(context).width;
    final cols = _columnCount(width);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final genrePills = source.isManga
        ? st.mangaGenres.map((g) => GenrePillItem(id: g.slug, label: g.name)).toList()
        : st.animeGenres.map((g) => GenrePillItem(id: g.genreId, label: g.title)).toList();

    final hasCarousel = source.isManga
        ? st.mangaCarousel.isNotEmpty
        : st.animeCarousel.isNotEmpty;
    final showCarouselSkeleton = st.carouselLoading && !st.carouselLoaded;
    final itemCount = source.isManga ? feed.mangaItems.length : feed.animeItems.length;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: Colors.white,
        backgroundColor: AppColors.surfaceElevated,
        edgeOffset: MediaQuery.paddingOf(context).top + 54,
        onRefresh: () => _handleRefresh(source),
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Compact minimalist top bar
            SliverAppBar(
              floating: true,
              snap: true,
              pinned: false,
              automaticallyImplyLeading: false,
              backgroundColor: AppColors.bg.withValues(alpha: 0.94),
              surfaceTintColor: Colors.transparent,
              toolbarHeight: 58,
              titleSpacing: 16,
              title: Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      context.go('/');
                    },
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(9),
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
                  GestureDetector(
                    onTap: () => showSourcePickerSheet(context, ref),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              color: source.accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            source.label,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.15,
                            ),
                          ),
                          const SizedBox(width: 3),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      context.push(AppRoutes.search(source: source));
                    },
                    tooltip: 'Cari',
                    icon: const Icon(Icons.search_rounded, size: 21),
                    color: AppColors.textSecondary,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      side: BorderSide(color: AppColors.borderSubtle),
                      minimumSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ),

            // Top Trending Carousel — tanpa heading agar bersih & fokus ke poster
            if (showCarouselSkeleton || hasCarousel)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 18),
                  child: SizedBox(
                    height: 234,
                    child: showCarouselSkeleton
                        ? ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: 5,
                            separatorBuilder: (_, __) => const SizedBox(width: 11),
                            itemBuilder: (_, __) => const MediaCardSkeleton(width: 132),
                          )
                        : ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: source.isManga
                                ? st.mangaCarousel.length
                                : st.animeCarousel.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 11),
                            itemBuilder: (context, index) {
                              if (source.isManga) {
                                final m = st.mangaCarousel[index];
                                final hero = 'hero-manga-${m.mangaId}-$index';
                                return MediaCard(
                                  width: 132,
                                  memCacheWidth: 340,
                                  title: m.title,
                                  posterUrl: m.coverUrl,
                                  heroTag: hero,
                                  topLeftBadge:
                                      m.hasExplicitFormat ? m.format : '#${index + 1}',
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
                                );
                              }
                              final a = st.animeCarousel[index];
                              final hero = 'hero-${source.id}-${a.animeId}-$index';
                              final ep = cleanEpisodeBadge(a.episodes);
                              final badge = source == MediaSource.samehadaku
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
                                onTap: () => _openAnimeItem(source, a, hero),
                              );
                            },
                          ),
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
                          dotColor: t.dotColor,
                        ),
                      )
                      .toList(),
                  onChanged: (tabId) {
                    setState(() {
                      st.activeTabId = tabId;
                      st.activeGenreId = null;
                    });
                    final target = st.feedFor('tab:$tabId');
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
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + kDockClearance),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.56,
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
                  padding: EdgeInsets.only(bottom: bottomInset + kDockClearance),
                  child: ErrorStateView(
                    title: 'Gagal memuat ${source.label}',
                    message: 'Server sedang sibuk atau koneksi internet terputus.',
                    onAction: () => _loadFeed(source, feedKey, refresh: true),
                  ),
                ),
              )
            else if (feed.loaded && itemCount == 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset + kDockClearance),
                  child: ErrorStateView(
                    icon: Icons.inbox_outlined,
                    title: 'Belum ada konten',
                    message: st.activeGenreId != null
                        ? 'Tidak ada judul ditemukan untuk genre ini.'
                        : 'Daftar masih kosong saat ini.',
                    actionLabel: st.activeGenreId != null ? 'Reset genre' : 'Muat ulang',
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
                    childAspectRatio: 0.56,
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
                        );
                      }
                      final a = feed.animeItems[index];
                      final hero = 'grid-${source.id}-$feedKey-${a.animeId}';
                      return MediaCard(
                        title: a.title,
                        posterUrl: a.poster,
                        heroTag: (a.isEpisodeLink || a.isBatchLink) ? null : hero,
                        topLeftBadge: a.topLeftBadgeLabel,
                        topRightScore: a.score,
                        metaLine: a.releasedOn?.isNotEmpty == true
                            ? a.releasedOn
                            : a.status,
                        onTap: () => _openAnimeItem(source, a, hero),
                      );
                    },
                    childCount: itemCount,
                  ),
                ),
              ),

              // Infinite scroll footer / retry
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 20, 16, bottomInset + kDockClearance),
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
                                onPressed: () => _loadFeed(source, feedKey, refresh: false),
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('Gagal memuat · Coba lagi'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(color: AppColors.borderMedium),
                                  shape: const StadiumBorder(),
                                ),
                              )
                            : feed.hasNext
                                ? OutlinedButton(
                                    onPressed: () =>
                                        _loadFeed(source, feedKey, refresh: false),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.textSecondary,
                                      side: BorderSide(color: AppColors.borderSubtle),
                                      shape: const StadiumBorder(),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 20,
                                        vertical: 10,
                                      ),
                                    ),
                                    child: const Text(
                                      'Muat lebih banyak',
                                      style: TextStyle(fontSize: 12.5),
                                    ),
                                  )
                                : const Text(
                                    'Sudah di akhir daftar',
                                    style: TextStyle(
                                      color: AppColors.textDim,
                                      fontSize: 11.5,
                                    ),
                                  ),
                  ),
                ),
              ),
            ],
          ],
        ),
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
