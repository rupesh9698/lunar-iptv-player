import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/app_providers.dart';
import '../../providers/live_tv_provider.dart';
import '../../services/cache_service.dart';
import '../../services/m3u_service.dart';
import 'sync_view.dart';

class SyncScreen extends ConsumerStatefulWidget {
  final bool isManualRefresh;
  const SyncScreen({super.key, this.isManualRefresh = false});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  final SyncStep _channels = SyncStep.channels();
  final SyncStep _guide = SyncStep.guide();
  final SyncStep _movies = SyncStep.movies();
  final SyncStep _series = SyncStep.series();

  late List<SyncStep> _items = [_channels, _guide, _movies, _series];

  bool _hasAnyFailure = false;
  bool _finished = false;
  int _active = -1;

  static const int _maxRetries = 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runSync());
  }

  // Strong retry with timeout
  Future<T> _withRetry<T>(
    Future<T> Function() operation, {
    required String operationName,
    int maxRetries = _maxRetries,
  }) async {
    int attempt = 0;

    while (attempt <= maxRetries) {
      try {
        return await operation().timeout(
          const Duration(seconds: 25),
          onTimeout: () => throw TimeoutException('$operationName timed out'),
        );
      } catch (e) {
        attempt++;

        if (attempt > maxRetries) {
          rethrow;
        }

        final delay = Duration(milliseconds: 700 * attempt);
        if (mounted && _active >= 0) {
          setState(() {
            _items[_active].subtitle = 'Retrying, $attempt of $maxRetries';
          });
        }
        await Future.delayed(delay);
      }
    }
    throw Exception('$operationName failed after $maxRetries retries');
  }

  Future<void> _runSync() async {
    final playlist = ref.read(activePlaylistProvider);
    if (playlist == null) {
      if (mounted) context.go('/home');
      return;
    }

    final cache = CacheService.instance;
    cache.setActivePlaylist(playlist.id);

    setState(() => _hasAnyFailure = false);

    // ── Guard: skip sync if data exists AND is fresh AND not manual ──────────
    // This prevents the double-sync-on-restart bug.
    if (!widget.isManualRefresh) {
      final hasData = cache.liveStreamsNonEmpty() ?? false;
      final isFresh = playlist.isM3u
          ? hasData // M3U: any cached data = fresh (no daily expiry)
          : hasData && !cache.isLiveStale(); // Xtream: check 24h expiry

      if (isFresh) {
        // Data is ready: go straight to home without showing sync screen
        if (mounted) context.go('/home');
        return;
      }
    }

    if (playlist.isM3u) {
      // ── M3U sync ────────────────────────────────────────────────────────
      setState(() => _items = [_channels, _guide]);

      var hasLive = cache.liveStreamsNonEmpty() ?? false;
      if (widget.isManualRefresh || cache.isLiveStale()) {
        await _step(_channels, () async {
          final m3uUrl = playlist.m3uUrl!;
          final (cats, streams) = await M3uService.fetchAndParse(m3uUrl);
          await cache.saveLiveCategories(cats);
          await cache.saveLiveStreams(streams);
          await cache.saveContentFlags(
            hasLive: streams.isNotEmpty,
            hasVod: false,
            hasSeries: false,
          );
          _channels.subtitle =
              '${syncCount(streams.length)} channels\n'
              '${syncCount(cats.length)} categories';
          hasLive = streams.isNotEmpty;
        });
      } else {
        _markDone(_channels, cache.lastUpdatedLive());
      }

      ref.invalidate(liveCategoriesProvider);
      ref.invalidate(liveAllStreamsProvider);
      await _guideStep(hasLive);
    } else {
      // ── Xtream sync ─────────────────────────────────────────────────────
      final service = ref.read(xtreamServiceProvider);
      if (service == null) {
        if (mounted) context.go('/home');
        return;
      }

      bool hasLive = false, hasVod = false, hasSeries = false;

      // Channels
      if (widget.isManualRefresh || cache.isLiveStale()) {
        await _step(_channels, () async {
          final cats = await _withRetry(
            () => service.getLiveCategories(),
            operationName: 'Live TV Categories',
          );
          final ch = await _withRetry(
            () => service.getLiveStreams(),
            operationName: 'Live TV Streams',
          );
          await cache.saveLiveCategories(cats);
          await cache.saveLiveStreams(ch);
          _channels.subtitle = '${syncCount(ch.length)} channels';
          hasLive = ch.isNotEmpty;
        });
      } else {
        _markDone(_channels, cache.lastUpdatedLive());
        hasLive = cache.liveStreamsNonEmpty() ?? true;
      }

      // The guide reads the channel list: load the new one first.
      ref.invalidate(liveCategoriesProvider);
      ref.invalidate(liveAllStreamsProvider);

      // Guide (only when there are channels)
      await _guideStep(hasLive);

      // Movies
      if (widget.isManualRefresh || cache.isVodStale()) {
        await _step(_movies, () async {
          final cats = await _withRetry(
            () => service.getVodCategories(),
            operationName: 'Movies Categories',
          );
          final streams = await _withRetry(
            () => service.getVodStreams(),
            operationName: 'Movies Library',
          );
          await cache.saveVodCategories(cats);
          await cache.saveVodStreams(streams);
          _movies.subtitle = '${syncCount(streams.length)} movies';
          hasVod = streams.isNotEmpty;
        });
      } else {
        _markDone(_movies, cache.lastUpdatedVod());
        hasVod = cache.vodStreamsNonEmpty() ?? true;
      }

      // Series
      if (widget.isManualRefresh || cache.isSeriesStale()) {
        await _step(_series, () async {
          final cats = await _withRetry(
            () => service.getSeriesCategories(),
            operationName: 'Series Categories',
          );
          final series = await _withRetry(
            () => service.getSeries(),
            operationName: 'Series Library',
          );
          await cache.saveSeriesCategories(cats);
          await cache.saveSeriesList(series);
          _series.subtitle = '${syncCount(series.length)} series';
          hasSeries = series.isNotEmpty;
        });
      } else {
        _markDone(_series, cache.lastUpdatedSeries());
        hasSeries = cache.seriesListNonEmpty() ?? true;
      }

      await cache.saveContentFlags(
        hasLive: hasLive,
        hasVod: hasVod,
        hasSeries: hasSeries,
      );

      ref.invalidate(vodCategoriesProvider);
      ref.invalidate(vodAllStreamsProvider);
      ref.invalidate(seriesCategoriesProvider);
      ref.invalidate(seriesAllListProvider);
    }

    ref.read(cacheLastSyncProvider.notifier).state = DateTime.now();

    if (mounted) {
      setState(() {
        _finished = true;
        _active = -1;
      });
    }

    await Future.delayed(const Duration(milliseconds: 1100));
    if (mounted) context.go('/home');
  }

  /// The TV guide step, shown only when the playlist has channels.
  Future<void> _guideStep(bool hasLive) async {
    if (!mounted) return;
    if (!hasLive) {
      setState(() => _items = [..._items]..remove(_guide));
      return;
    }
    await _step(_guide, () async {
      final r = await ref
          .read(epgCacheProvider.notifier)
          .syncExternalGuide(force: widget.isManualRefresh);
      _guide.subtitle = guideSyncSubtitle(r);
    });
  }

  void _markDone(SyncStep step, DateTime? ts) {
    if (!mounted) return;
    setState(() {
      step.status = SyncStatus.done;
      step.subtitle = ts != null ? 'Synced ${syncRelTime(ts)}' : 'Up to date';
    });
  }

  Future<void> _step(SyncStep step, Future<void> Function() work) async {
    if (!mounted) return;

    setState(() {
      _active = _items.indexOf(step);
      step.status = SyncStatus.loading;
      step.subtitle = null;
      step.errorMessage = null;
    });

    try {
      await work();
      if (mounted) {
        setState(() => step.status = SyncStatus.done);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          step.status = SyncStatus.failed;
          step.subtitle = "Couldn't sync this time";
          step.errorMessage = e.toString();
          _hasAnyFailure = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SyncProgressView(
    items: _items,
    active: _active,
    finished: _finished,
    hasAnyFailure: _hasAnyFailure,
  );
}

/// Sync screen with fake progress, for previews / widget tests.
/// [states]: one of 'idle', 'loading', 'done', 'failed' per card.
@visibleForTesting
Widget debugSyncPreview(
  List<String> states, {
  List<String?> subtitles = const [],
  bool finished = false,
}) {
  final items = [
    SyncStep.channels(),
    SyncStep.guide(),
    SyncStep.movies(),
    SyncStep.series(),
  ];
  for (var i = 0; i < states.length; i++) {
    items[i].status = SyncStatus.values.byName(states[i]);
    if (i < subtitles.length) items[i].subtitle = subtitles[i];
  }
  return SyncProgressView(
    items: items,
    active: states.indexOf('loading'),
    finished: finished,
    hasAnyFailure: states.contains('failed'),
  );
}
