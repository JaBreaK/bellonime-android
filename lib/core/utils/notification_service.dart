import 'dart:convert';
import 'package:flutter/services.dart';
import '../../data/models/library_models.dart';
import '../../data/repositories/anime_repository.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/manga_repository.dart';
import '../constants/app_constants.dart';
import 'app_updater.dart';
import 'formatters.dart';

class AppNotificationService {
  AppNotificationService(this._repo);

  static const MethodChannel _channel =
      MethodChannel('com.bellonime.app/notifications');
  static const String channelEpisodes = 'bellonime_episodes';
  static const String channelUpdates = 'bellonime_updates';

  final LibraryRepository _repo;
  bool _checking = false;

  void setTapListener(void Function(String payload) onTap) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationTap' && call.arguments is String) {
        onTap(call.arguments as String);
      }
    });
  }

  Future<String?> consumeInitialPayload() async {
    try {
      final res = await _channel.invokeMethod<String>('consumeInitialPayload');
      return (res != null && res.isNotEmpty) ? res : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('hasPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    try {
      return (await _channel.invokeMethod<bool>('requestPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> scheduleBackgroundChecks(bool enabled) async {
    try {
      await _channel.invokeMethod<void>(
        'schedulePeriodicCheck',
        {'enabled': enabled},
      );
    } catch (_) {}
  }

  Future<bool> showPhoneNotification({
    required int id,
    required String channelId,
    required String title,
    required String body,
    required Map<String, dynamic> payload,
  }) async {
    try {
      final shown = await _channel.invokeMethod<bool>('showNotification', {
        'id': id,
        'channelId': channelId,
        'title': title,
        'body': body,
        'payload': jsonEncode(payload),
      });
      return shown == true;
    } catch (_) {
      return false;
    }
  }

  static const Duration _bookmarkCheckCooldown = Duration(minutes: 30);

  /// Periksa rilis aplikasi baru + episode/chapter terbaru dari daftar bookmark.
  /// Mengembalikan daftar [AppNotificationItem] baru yang ditemukan.
  Future<List<AppNotificationItem>> checkAllUpdates({
    required List<BookmarkItem> bookmarks,
    required AnimeRepository animeRepo,
    required MangaRepository mangaRepo,
    required AppUpdaterService updater,
    required bool notifyPhone,
    bool forceAppUpdateCheck = false,
    bool forceBookmarkCheck = false,
    bool allowWebViewFallback = false,
    UpdateCheckResult? precheckedUpdate,
  }) async {
    if (_checking) return const [];
    _checking = true;
    final discovered = <AppNotificationItem>[];

    try {
      // 1) Cek update aplikasi terbaru di GitHub Releases
      final updRes = precheckedUpdate ??
          await updater.checkForUpdate(force: forceAppUpdateCheck);
      if (updRes.status == UpdateCheckStatus.available && updRes.update != null) {
        final info = updRes.update!;
        final lastNotified = normalizeVersionTag(_repo.loadNotifiedAppVersion());
        if (lastNotified != info.version) {
          final item = AppNotificationItem(
            id: 'update::${info.version}',
            type: 'appUpdate',
            title: 'Pembaruan BelloNime v${info.version}',
            body: 'Versi baru tersedia (${info.abiLabel}). Ketuk untuk lihat changelog & pasang.',
            seriesId: info.version,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          );
          discovered.add(item);
          await _repo.saveNotifiedAppVersion(info.version);
          if (notifyPhone) {
            await showPhoneNotification(
              id: 9500,
              channelId: channelUpdates,
              title: item.title,
              body: item.body,
              payload: {'type': 'appUpdate', 'version': info.version},
            );
          }
        }
      }

      // 2) Cek episode/chapter terbaru dari bookmark (throttle 30 menit saat startup agar tidak membebani jaringan)
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastBmCheck = _repo.loadLastBookmarkCheckAt();
      final shouldCheckBookmarks = forceBookmarkCheck ||
          lastBmCheck <= 0 ||
          (nowMs - lastBmCheck) >= _bookmarkCheckCooldown.inMilliseconds;

      if (bookmarks.isNotEmpty && shouldCheckBookmarks) {
        await _repo.saveLastBookmarkCheckAt(nowMs);
        final snapshots = Map<String, String>.from(_repo.loadNotifSnapshots());
        var snapChanged = false;
        final targets = bookmarks.take(12).toList();

        for (var i = 0; i < targets.length; i += 2) {
          final batch = targets.sublist(
            i,
            i + 2 > targets.length ? targets.length : i + 2,
          );
          await Future.wait(
            batch.map((bm) async {
              final snapKey = '${bm.source.id}::${bm.mediaId}';
              if (bm.source.isAnime) {
                final detail = await animeRepo.fetchDetail(
                  bm.source,
                  bm.mediaId,
                  allowWebViewFallback: allowWebViewFallback,
                );
                final latest = detail?.latestEpisode;
                if (latest == null || latest.episodeId.isEmpty) return;

                final prev = snapshots[snapKey] ?? '';
                if (prev.isEmpty) {
                  snapshots[snapKey] = latest.episodeId;
                  snapChanged = true;
                  return;
                }
                if (prev != latest.episodeId) {
                  snapshots[snapKey] = latest.episodeId;
                  snapChanged = true;
                  final epNum = parseEpisodeNumber(latest.title);
                  final epLabel = epNum != null
                      ? 'Episode ${epNum == epNum.truncateToDouble() ? epNum.toInt() : epNum}'
                      : (latest.title.isNotEmpty ? latest.title : 'Episode terbaru');
                  final item = AppNotificationItem(
                    id: 'ep::${bm.source.id}::${latest.episodeId}',
                    type: 'episode',
                    title: 'Episode Baru · ${bm.title}',
                    body: '$epLabel sudah tersedia di ${bm.source.label}.',
                    source: bm.source,
                    seriesId: bm.mediaId,
                    entryId: latest.episodeId,
                    poster: bm.poster,
                    createdAt: DateTime.now().millisecondsSinceEpoch,
                  );
                  discovered.add(item);
                  if (notifyPhone) {
                    await showPhoneNotification(
                      id: item.id.hashCode & 0x7fffffff,
                      channelId: channelEpisodes,
                      title: item.title,
                      body: item.body,
                      payload: {
                        'type': 'episode',
                        'source': bm.source.id,
                        'seriesId': bm.mediaId,
                        'entryId': latest.episodeId,
                        'poster': bm.poster,
                      },
                    );
                  }
                }
              } else {
                final latest = await mangaRepo.fetchLatestChapter(bm.mediaId);
                if (latest == null || latest.chapterId.isEmpty) return;

                final prev = snapshots[snapKey] ?? '';
                if (prev.isEmpty) {
                  snapshots[snapKey] = latest.chapterId;
                  snapChanged = true;
                  return;
                }
                if (prev != latest.chapterId) {
                  snapshots[snapKey] = latest.chapterId;
                  snapChanged = true;
                  final chLabel = latest.chapterNumber.isNotEmpty
                      ? 'Chapter ${latest.chapterNumber}'
                      : 'Chapter terbaru';
                  final item = AppNotificationItem(
                    id: 'ch::belloreaper::${latest.chapterId}',
                    type: 'chapter',
                    title: 'Chapter Baru · ${bm.title}',
                    body: '$chLabel sudah tersedia di Belloreaper.',
                    source: MediaSource.belloreaper,
                    seriesId: bm.mediaId,
                    entryId: latest.chapterId,
                    poster: bm.poster,
                    createdAt: DateTime.now().millisecondsSinceEpoch,
                  );
                  discovered.add(item);
                  if (notifyPhone) {
                    await showPhoneNotification(
                      id: item.id.hashCode & 0x7fffffff,
                      channelId: channelEpisodes,
                      title: item.title,
                      body: item.body,
                      payload: {
                        'type': 'chapter',
                        'source': MediaSource.belloreaper.id,
                        'seriesId': bm.mediaId,
                        'entryId': latest.chapterId,
                        'title': bm.title,
                        'poster': bm.poster,
                      },
                    );
                  }
                }
              }
            }),
          );
        }

        if (snapChanged) {
          await _repo.saveNotifSnapshots(snapshots);
        }
      }
    } catch (_) {
    } finally {
      _checking = false;
    }

    return discovered;
  }
}
