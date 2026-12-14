part of 'detail_screen.dart';

extension DetailController on _DetailScreenState {
  void _onStoreChanged() {
    if (mounted) ref.invalidate(detailStateProvider(widget.drama.id));
  }

  Future<void> _load() async {
    final detail = await _detailNotifier.load(
      widget.drama,
      watched: widget.store.watched(widget.drama.id),
      profileEpoch: _profileEpoch,
      currentEpoch: () => widget.store.profileEpoch,
      pageSize: episodePageSize,
    );
    if (detail == null || !mounted) return;
    final generation = _detailNotifier.generation;
    final merged = detail.drama;
    widget.repository.catalogUpdates.publish(merged, retryCover: true);
    {
      unawaited(_supplement(merged, generation));
      await saveUserChange(context, () => widget.store.refreshDrama(merged));
      if (mounted &&
          generation == _detailNotifier.generation &&
          _profileEpoch == widget.store.profileEpoch &&
          !_initialActionHandled &&
          detail.episodes.isNotEmpty) {
        _initialActionHandled = true;
        if (widget.resumeOnOpen) {
          unawaited(
            _play(
              resumeEpisodeIndex(
                detail.episodes,
                widget.store.watched(merged.id),
              ),
              resume: true,
            ),
          );
        } else if (widget.downloadOnOpen && widget.store.canDownload) {
          unawaited(_download());
        } else {
          // 用户停在详情页看分集时，后台先把「继续观看」那一集（或第一集）
          // 的播放地址解析好。点播放时 PlayerScreen 直接命中，起播少一次往返。
          _warmFirstEpisode(detail);
        }
      }
    }
  }

  /// 预热详情页最可能被播放的那一集。
  ///
  /// 只在用户确实停在详情页时做：打开即播（resumeOnOpen）与打开即下载
  /// （downloadOnOpen）两条路径不需要预热，前者马上进播放器、后者根本不播。
  void _warmFirstEpisode(DramaDetail detail) {
    if (detail.episodes.isEmpty ||
        _profileEpoch != widget.store.profileEpoch ||
        widget.store.locked ||
        !widget.store.allowsSource(detail.drama.source)) {
      return;
    }
    final index = resumeEpisodeIndex(
      detail.episodes,
      widget.store.watched(detail.drama.id),
    );
    if (index < 0 || index >= detail.episodes.length) return;
    _preloader.prepare(detail.drama, detail.episodes[index]);
  }

  Future<void> _supplement(Drama drama, int generation) async {
    try {
      final fresh = await widget.repository.supplementMetadata(drama);
      if (!mounted ||
          generation != _detailNotifier.generation ||
          fresh == null ||
          _detail == null) {
        return;
      }
      final updated = _detail!.drama.merge(fresh);
      _detailNotifier.replaceDrama(updated);
      widget.repository.catalogUpdates.publish(updated);
      await saveUserChange(context, () => widget.store.refreshDrama(updated));
    } catch (error, stackTrace) {
      // 详情页补全元数据失败不影响主流程，但「封面/简介为什么没更新」要可查。
      DiaryService.add('[Detail] 元数据补全失败: $error\n$stackTrace');
    }
  }

  Future<void> _download() async {
    final detail = _detail;
    if (detail == null ||
        !widget.store.canDownload ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    final selection = await Navigator.of(context).push<DownloadSelection>(
      WeftPageRoute<DownloadSelection>(
        builder: (_) => DownloadPicker(
          detail: detail,
          preferences: widget.store.downloadPreferences,
        ),
      ),
    );
    if (selection == null ||
        !mounted ||
        !widget.store.canDownload ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    try {
      final added = await widget.repository.enqueueDownloads(
        detail,
        selection.episodes,
        quality: selection.quality,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(added == 0 ? '所选集数已在下载列表中' : '已加入 $added 集，已有任务自动跳过'),
          action: SnackBarAction(
            label: '查看',
            onPressed: () {
              Navigator.of(context).push(
                WeftPageRoute<void>(
                  builder: (_) => DownloadsScreen(
                    repository: widget.repository,
                    store: widget.store,
                  ),
                ),
              );
            },
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _crossSource() async {
    final currentDrama = _detail?.drama ?? widget.drama;
    final picked = await showSourceSheet(
      context,
      repository: widget.repository,
      drama: currentDrama,
      // 聚合视图带来的同名候选先铺出来，用户不用等跨源搜索。
      preset: [
        for (final candidate in widget.switchSources)
          if (candidate.dramaId != currentDrama.id)
            candidate.toDrama(
              widget.switchTitle.isEmpty
                  ? currentDrama.title
                  : widget.switchTitle,
            ),
      ],
    );
    if (picked == null || !mounted) return;
    final current = currentDrama;
    if (picked.id == current.id) return;
    // 换源后沿用原剧名与分类，其余字段（id/源/集数/封面）以新站源为准。
    final switched = Drama(
      id: picked.id,
      source: picked.source,
      sourceId: picked.sourceId,
      title: current.title.isEmpty ? picked.title : current.title,
      description: current.description,
      cover: picked.cover.isEmpty ? current.cover : picked.cover,
      episodes: picked.episodes,
      category: current.category,
      vip: picked.vipStatus,
      tags: current.tags,
    );
    await saveUserChange(context, () => widget.store.refreshDrama(switched));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      WeftPageRoute<void>(
        builder: (_) => DetailScreen(
          drama: switched,
          repository: widget.repository,
          store: widget.store,
          // 换源后仍保留候选列表，可以继续换。
          switchSources: widget.switchSources,
          switchTitle: widget.switchTitle,
          adultView: widget.adultView,
        ),
      ),
    );
  }

  Future<void> _play(int index, {bool resume = false}) async {
    final detail = _detail;
    if (detail == null ||
        index < 0 ||
        index >= detail.episodes.length ||
        _profileEpoch != widget.store.profileEpoch ||
        !widget.store.allowsSource(detail.drama.source)) {
      return;
    }
    if (detail.episodes[index].vip &&
        detail.drama.source != SourceSite.dsd.id) {
      // 服务端锁 VIP 时，换源是唯一能拿到正片的路径，直接给出口。
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('这是一集 VIP 内容'),
          content: const Text('当前站源可能只提供试看。可以换到其他站源找同一部剧的完整版本。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, null),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'cross'),
              child: const Text('同名换源'),
            ),
            FilledButton(
              autofocus: AppLayout.isTelevision(context),
              onPressed: () => Navigator.pop(context, 'play'),
              child: const Text('仍然试看'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'cross') {
        await _crossSource();
        return;
      }
      if (choice != 'play') return;
    }
    final saved = widget.store.watched(detail.drama.id);
    final position =
        resume &&
            saved?.episode == detail.episodes[index].number &&
            !saved!.finished
        ? saved.position
        : 0.0;
    if (!mounted || _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    // 起播失败时记下来，从播放器回来后给出换源出口。
    String playbackError = '';
    await Navigator.of(context).push(
      WeftPageRoute<void>(
        route: WeftRoute.player,
        builder: (_) => PlayerScreen(
          detail: detail,
          initialIndex: index,
          initialPosition: position,
          repository: widget.repository,
          store: widget.store,
          // 复用详情页的预加载器：本页预热过的播放地址能直接命中。
          preloader: _preloader,
          onPlaybackFailed: (message) => playbackError = message,
        ),
      ),
    );
    if (!mounted) return;
    ref.invalidate(detailStateProvider(widget.drama.id));
    if (playbackError.isNotEmpty) {
      await _offerSourceSwitch(playbackError);
    }
  }

  /// 当前站源播不了时，主动提供换源出口。
  ///
  /// 聚合视图里同一部剧往往有多个源，换源是比「重试」更可能成功的操作，
  /// 所以放在失败提示的第一位。

  Future<void> _offerSourceSwitch(String message) async {
    if (widget.switchSources.length <= 1) {
      // 没有其它候选就只提示，不弹无意义的换源按钮。
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('这一集播不了'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('这个站源播不了这一集'),
        content: Text('$message\n\n同一部剧还有其它站源，可以换一个试试。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('留在这里'),
          ),
          FilledButton(
            autofocus: AppLayout.isTelevision(context),
            onPressed: () => Navigator.pop(context, 'switch'),
            child: const Text('切换站源'),
          ),
        ],
      ),
    );
    if (choice == 'switch' && mounted) {
      await _crossSource();
    }
  }

  Future<void> _openSeriesDrama(Drama drama) async {
    if (_profileEpoch != widget.store.profileEpoch ||
        drama.id == (_detail?.drama.id ?? widget.drama.id)) {
      return;
    }
    final anchor = _detail?.drama ?? widget.drama;
    if (widget.store.following(anchor.id)?.seriesSeasons[drama.id]?.read ==
        false) {
      await saveUserChange(
        context,
        () => widget.store.markSeriesSeasonRead(anchor.id, drama.id),
      );
      if (!mounted) return;
    }
    await Navigator.of(context).pushReplacement(
      WeftPageRoute<void>(
        builder: (_) => DetailScreen(
          drama: drama,
          repository: widget.repository,
          store: widget.store,
        ),
      ),
    );
  }

  /// 线路列表：同一部剧在当前聚合结果里有几个站源可选。
  ///
  /// 影视仓式的用法是「一条剧 → 多条线路」，用户先看有几条、再挑一条播。
  /// 默认播放剧集最多的那条，其余在这里一键切换。

  Future<void> _switchTo(AggregatedSource route) async {
    final drama = route.toDrama(
      widget.switchTitle.isEmpty ? widget.drama.title : widget.switchTitle,
    );
    if (drama.source == widget.drama.source) return;
    await Navigator.of(context).pushReplacement(
      WeftPageRoute<void>(
        builder: (_) => DetailScreen(
          drama: drama,
          repository: widget.repository,
          store: widget.store,
          switchSources: widget.switchSources,
          switchTitle: widget.switchTitle,
          adultView: widget.adultView,
        ),
      ),
    );
  }

  @override
  void _locateEpisode(int index) {
    final episodes = _detail!.episodes;
    _detailNotifier.setEpisodePage(index ~/ episodePageSize);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _episodeAnchor.currentContext;
      if (!mounted || anchor == null || !_detailScroll.hasClients) return;
      final render = anchor.findRenderObject();
      if (render is! RenderBox || !render.hasSize) return;
      final viewport = RenderAbstractViewport.maybeOf(render);
      if (viewport == null) return;
      final start = viewport.getOffsetToReveal(render, 0).offset;
      final extent = math.max(
        54,
        MediaQuery.textScalerOf(context).scale(20) + 30,
      );
      final columns = _episodeColumns(render.size.width, episodes);
      final target =
          start +
          render.size.height +
          (index % episodePageSize ~/ columns) * (extent + 10) -
          _detailScroll.position.viewportDimension * .3;
      _detailScroll.animateTo(
        target.clamp(0.0, _detailScroll.position.maxScrollExtent),
        duration: WeftDimens.durationSelection,
        curve: Curves.easeOut,
      );
    });
  }
}
