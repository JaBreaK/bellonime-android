import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/media_card.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/quick_media_sheet.dart';
import '../../widgets/source_dot.dart';
import '../../../core/theme/app_tokens.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialSource});

  final MediaSource? initialSource;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late MediaSource _source;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  Timer? _debounce;
  CancelToken? _cancelToken;
  bool _isCompact = false;

  String _activeQuery = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasError = false;
  bool _hasNextManga = false;
  int _mangaPage = 1;

  List<AnimeItem> _animeResults = const [];
  List<MangaItem> _mangaResults = const [];

  @override
  void initState() {
    super.initState();
    _source = widget.initialSource ?? ref.read(activeSourceProvider);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cancelToken?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final compact =
        _scrollController.hasClients && _scrollController.offset > 36;
    if (compact != _isCompact) {
      setState(() => _isCompact = compact);
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _cancelToken?.cancel();
      setState(() {
        _activeQuery = '';
        _loading = false;
        _hasError = false;
        _animeResults = const [];
        _mangaResults = const [];
        _hasNextManga = false;
        _loadingMore = false;
      });
      return;
    }
    if (trimmed.length < 2) {
      setState(() {});
      return;
    }
    setState(() {});
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _executeSearch(trimmed, saveRecent: false);
    });
  }

  void _onSubmit(String value) {
    _debounce?.cancel();
    // Tutup keyboard di Android saat user tekan Enter / tombol Search IME.
    _focusNode.unfocus();
    FocusScope.of(context).unfocus();
    final trimmed = value.trim();
    if (trimmed.length < 2) return;
    _executeSearch(trimmed, saveRecent: true);
  }

  Future<void> _executeSearch(String query, {required bool saveRecent}) async {
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _activeQuery = query;
      _loading = true;
      _loadingMore = false;
      _hasError = false;
      _mangaPage = 1;
      _hasNextManga = false;
    });

    if (saveRecent) {
      ref.read(recentSearchesProvider.notifier).add(query);
    }

    if (_source.isManga) {
      // Kosongkan sort saat pencarian agar memakai relevansi Meilisearch Shinigami v1.
      final res = await ref.read(mangaRepositoryProvider).fetchMangaList(
            page: 1,
            pageSize: AppConstants.mangaSearchPageSize,
            sort: '',
            sortOrder: '',
            query: query,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) return;
      if (res == null) {
        setState(() {
          _loading = false;
          _hasError = true;
          _mangaResults = const [];
        });
        return;
      }
      setState(() {
        _loading = false;
        _mangaResults = res.items;
        _hasNextManga = res.hasNext;
      });
    } else {
      // null = gagal ambil data (jaringan/server), list kosong = memang
      // tidak ada hasil. Bedakan agar user dapat tombol coba lagi.
      final list = await ref.read(animeRepositoryProvider).search(
            _source,
            query,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) return;
      if (list == null) {
        setState(() {
          _loading = false;
          _hasError = true;
          _animeResults = const [];
        });
        return;
      }
      setState(() {
        _loading = false;
        _animeResults = list;
      });
    }
  }

  Future<void> _loadMoreManga() async {
    if (_loadingMore || !_hasNextManga || _activeQuery.isEmpty) return;
    // Token dan konteks ditangkap di awal: kalau query/sumber berubah saat
    // load-more jalan, _executeSearch membatalkan token ini dan hasil lama
    // dibuang, tidak nyangkut ke hasil baru.
    final token = _cancelToken;
    final queryAtStart = _activeQuery;
    final sourceAtStart = _source;
    setState(() => _loadingMore = true);
    final nextPage = _mangaPage + 1;
    final res = await ref.read(mangaRepositoryProvider).fetchMangaList(
          page: nextPage,
          pageSize: AppConstants.mangaSearchPageSize,
          sort: '',
          sortOrder: '',
          query: queryAtStart,
          cancelToken: token,
        );
    if (!mounted ||
        (token?.isCancelled ?? false) ||
        _activeQuery != queryAtStart ||
        _source != sourceAtStart) {
      return;
    }
    if (res == null) {
      setState(() => _loadingMore = false);
      return;
    }
    final seen = _mangaResults.map((e) => e.mangaId).toSet();
    final merged = [
      ..._mangaResults,
      ...res.items.where((e) => seen.add(e.mangaId)),
    ];
    setState(() {
      _mangaPage = nextPage;
      _mangaResults = merged;
      _hasNextManga = res.hasNext;
      _loadingMore = false;
    });
  }

  void _switchSource(MediaSource src) {
    if (src == _source) return;
    AppHaptics.selection();
    _cancelToken?.cancel();
    setState(() {
      _source = src;
      _animeResults = const [];
      _mangaResults = const [];
      _hasNextManga = false;
      _hasError = false;
    });
    final q = _controller.text.trim();
    if (q.length >= 2) {
      _executeSearch(q, saveRecent: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final recent = ref.watch(recentSearchesProvider);
    final settings = ref.watch(appSettingsProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final width = MediaQuery.sizeOf(context).width;
    final cols = settings.gridDensity.resolveColumns(width);
    final gridAspectRatio = mediaCardGridAspectRatio(
      cellWidth: mediaCardGridCellWidth(width, cols),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final resultCount =
        _source.isManga ? _mangaResults.length : _animeResults.length;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: CustomScrollView(
        controller: _scrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          // SliverAppBar dengan kolom pencarian yang mengecil ke atas saat di-scroll.
          SliverAppBar(
            pinned: true,
            floating: false,
            automaticallyImplyLeading: false,
            backgroundColor:
                AppColors.bg.withValues(alpha: AppAlpha.surfaceScrim),
            surfaceTintColor: Colors.transparent,
            toolbarHeight: _isCompact ? 62 : 74,
            titleSpacing: 14,
            title: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: Curves.easeOutCubic,
              height: _isCompact ? 42 : 48,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(_isCompact ? 12 : 14),
                border: Border.all(
                  color: _focusNode.hasFocus
                      ? AppColors.borderStrong
                      : AppColors.borderMedium,
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {
                      _focusNode.unfocus();
                      context.pop();
                    },
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    color: AppColors.textSecondary,
                    tooltip: 'Kembali',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 40),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: _isCompact ? 13.5 : 14.5,
                        fontWeight: FontWeight.w400,
                      ),
                      cursorColor: Colors.white,
                      decoration: InputDecoration(
                        hintText: _source.isManga
                            ? 'Cari manga atau manhwa...'
                            : 'Cari anime di ${_source.label}...',
                        hintStyle: TextStyle(
                          color: AppColors.textDim,
                          fontSize: _isCompact ? 13 : 14,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 10),
                      ),
                      onChanged: _onQueryChanged,
                      onSubmitted: _onSubmit,
                    ),
                  ),
                  if (_controller.text.isNotEmpty)
                    IconButton(
                      onPressed: () {
                        _controller.clear();
                        _onQueryChanged('');
                        _focusNode.requestFocus();
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: AppColors.textMuted,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.only(right: 12),
                      child: Icon(Icons.search_rounded,
                          size: 19, color: AppColors.textDim),
                    ),
                ],
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: Container(
                height: 44,
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: _isCompact
                          ? AppColors.borderSubtle
                          : Colors.transparent,
                    ),
                  ),
                ),
                // Tepi kanan memudar sebagai tanda barisan chip bisa
                // digeser, bukan terpotong karena kesalahan layout.
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: [0.0, 0.93, 1.0],
                    colors: [
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 12),
                    child: Row(
                      children: [
                        for (final src in MediaSource.values) ...[
                          _SourceChip(
                            source: src,
                            active: src == _source,
                            onTap: () => _switchSource(src),
                          ),
                          if (src != MediaSource.values.last)
                            const SizedBox(width: 7),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Body states
          if (_activeQuery.isEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                child: recent.isEmpty
                    ? ErrorStateView(
                        icon: Icons.search_rounded,
                        title: 'Cari di ${_source.label}',
                        message: _source.isManga
                            ? 'Ketik minimal 2 huruf lalu tekan Cari di keyboard untuk hasil relevansi terbaik.'
                            : 'Ketik judul anime favoritmu lalu tekan Cari di keyboard.',
                        compact: true,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Pencarian terakhir',
                                style: AppType.body
                                    .copyWith(color: AppColors.textMuted),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () => ref
                                    .read(recentSearchesProvider.notifier)
                                    .clear(),
                                style: TextButton.styleFrom(
                                  foregroundColor: AppColors.textDim,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text('Hapus',
                                    style:
                                        TextStyle(fontSize: AppType.bodySize)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final term in recent)
                                _RecentChip(
                                  label: term,
                                  onTap: () {
                                    _controller.text = term;
                                    _controller.selection =
                                        TextSelection.collapsed(
                                      offset: term.length,
                                    );
                                    _onSubmit(term);
                                  },
                                  onRemove: () => ref
                                      .read(recentSearchesProvider.notifier)
                                      .remove(term),
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
            ),
          ] else if (_loading) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 12,
                  childAspectRatio: gridAspectRatio,
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, __) => const MediaCardSkeleton(),
                  childCount: cols * 3,
                ),
              ),
            ),
          ] else if (_hasError) ...[
            SliverToBoxAdapter(
              child: ErrorStateView(
                title: 'Gagal memuat hasil pencarian',
                message: 'Periksa koneksi internetmu lalu coba lagi.',
                onAction: () => _executeSearch(_activeQuery, saveRecent: false),
              ),
            ),
          ] else if (resultCount == 0) ...[
            SliverToBoxAdapter(
              child: ErrorStateView(
                icon: Icons.search_off_rounded,
                title: 'Tidak ditemukan',
                message:
                    'Tidak ada hasil untuk "$_activeQuery" di ${_source.label}.',
              ),
            ),
          ] else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Text(
                  '$resultCount hasil untuk "$_activeQuery"',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: AppType.bodySize,
                    fontFeatures: kTabularFigures,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                  16, 0, 16, _hasNextManga ? 12 : bottomInset + 28),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 12,
                  childAspectRatio: gridAspectRatio,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    if (_source.isManga) {
                      final m = _mangaResults[index];
                      final hero = 'search-manga-${m.mangaId}';
                      return MediaCard(
                        title: m.title,
                        posterUrl: m.coverUrl,
                        heroTag: hero,
                        topLeftBadge: m.format,
                        topRightScore: m.formattedRate,
                        metaLine: m.latestChapterNumber != null
                            ? 'Ch. ${m.latestChapterNumber}'
                            : m.releaseYear,
                        onTap: () {
                          ref
                              .read(recentSearchesProvider.notifier)
                              .add(_activeQuery);
                          context.push(
                            AppRoutes.mangaDetail(
                              m.mangaId,
                              poster: m.coverUrl,
                              title: m.title,
                              heroTag: hero,
                            ),
                          );
                        },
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
                    final a = _animeResults[index];
                    final hero = 'search-${_source.id}-${a.animeId}';
                    return MediaCard(
                      title: a.title,
                      posterUrl: a.poster,
                      heroTag: (a.isEpisodeLink || a.isBatchLink) ? null : hero,
                      topLeftBadge: a.topLeftBadgeLabel,
                      topRightScore: a.score,
                      metaLine: a.status?.isNotEmpty == true
                          ? a.status
                          : a.releasedOn,
                      onTap: () {
                        ref
                            .read(recentSearchesProvider.notifier)
                            .add(_activeQuery);
                        if (a.isBatchLink) {
                          context
                              .push(AppRoutes.animeBatch(_source, a.animeId));
                        } else if (a.isEpisodeLink) {
                          context.push(
                            AppRoutes.animeWatch(_source, a.targetId,
                                poster: a.poster),
                          );
                        } else {
                          context.push(
                            AppRoutes.animeDetail(
                              _source,
                              a.animeId,
                              poster: a.poster,
                              title: a.title,
                              heroTag: hero,
                            ),
                          );
                        }
                      },
                      onLongPress: (a.isEpisodeLink || a.isBatchLink)
                          ? null
                          : () => showQuickMediaSheet(
                                context,
                                ref,
                                mediaId: a.animeId,
                                title: a.title,
                                poster: a.poster,
                                source: _source,
                                score: a.score,
                                subtitle: a.status?.isNotEmpty == true
                                    ? a.status
                                    : a.releasedOn,
                                onOpenDetail: () => context.push(
                                  AppRoutes.animeDetail(
                                    _source,
                                    a.animeId,
                                    poster: a.poster,
                                    title: a.title,
                                    heroTag: hero,
                                  ),
                                ),
                              ),
                    );
                  },
                  childCount: resultCount,
                ),
              ),
            ),
            if (_source.isManga && _hasNextManga)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 28),
                  child: Center(
                    child: OutlinedButton(
                      onPressed: _loadingMore ? null : _loadMoreManga,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: AppColors.borderMedium),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 22, vertical: 11),
                      ),
                      child: _loadingMore
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Muat lebih banyak',
                              style: AppType.body,
                            ),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.source,
    required this.active,
    required this.onTap,
  });

  final MediaSource source;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.fast),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? Colors.white : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(
            color: active ? Colors.white : AppColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SourceDot(source: source),
            const SizedBox(width: 6),
            Text(
              source.label,
              style: TextStyle(
                color: active ? AppColors.bgDeep : AppColors.textMuted,
                fontSize: AppType.bodySize,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentChip extends StatelessWidget {
  const _RecentChip({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(AppRadius.card)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history_rounded,
                      size: 13.5, color: AppColors.textDim),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: AppType.bodySize,
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: onRemove,
            borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(AppRadius.card)),
            child: const Padding(
              padding: EdgeInsets.fromLTRB(4, 7, 10, 7),
              child: Icon(Icons.close_rounded,
                  size: 13.5, color: AppColors.textDim),
            ),
          ),
        ],
      ),
    );
  }
}
