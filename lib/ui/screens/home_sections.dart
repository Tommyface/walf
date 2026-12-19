part of 'home_screen.dart';

extension HomeSections on _HomeScreenState {
  Widget _tabStack({required bool desktop, required bool television}) {
    _tabVisited.add(_tab);
    return IndexedStack(
      index: _tab,
      children: [
        for (var index = tabDiscover; index < tabCount; index++)
          // 没访问过的 tab 先占位，避免启动时把四个页面全构建一遍；
          // 访问过之后每次 build 都重新构建，靠位置与类型复用 Element，
          // 于是 State（滚动位置、已加载列表）保留，数据也保持最新。
          _tabVisited.contains(index)
              ? _buildTabPage(index, desktop: desktop, television: television)
              : const SizedBox.shrink(),
      ],
    );
  }

  Widget _buildTabPage(
    int tab, {
    required bool desktop,
    required bool television,
  }) => switch (tab) {
    tabDiscover =>
      widget.store.sources.isEmpty
          ? StatusPanel(
              icon: Icons.power_off_outlined,
              title: '暂无可用站源',
              message: '请联系管理员，或到「设置 → 播放源插件」导入插件。',
              action: '去导入插件',
              onRetry: _openPlugins,
            )
          : Column(
              children: [
                // 设计稿首页第一个元素是搜索框，不是大标题。内容从屏幕 0 开始，
                // 只靠状态栏内边距避让——大标题会占掉首屏 1/6 高度，而首屏该给内容。
                if (!television && !_feedState.selectionMode)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WeftDimens.pagePadding,
                      WeftDimens.screenTopPad,
                      WeftDimens.pagePadding,
                      4,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: HomeSearchBar(onTap: _toggleSearch)),
                        const SizedBox(width: 8),
                        // 聚合模式：走多选站源面板，结果写进
                        // AggregateController.selectedSources——聚合 body 只认
                        // 这份状态。普通浏览模式：沿用单组切换。
                        if (_feedState.aggregateFirst)
                          _HeaderIcon(
                            key: const ValueKey('aggregate-source-picker'),
                            tooltip: '选择站源',
                            icon: Icons.filter_alt_rounded,
                            onTap: _pickAggregateSources,
                          )
                        else if (_sourceGroups.length > 1)
                          _HeaderIcon(
                            key: const ValueKey('source-switch'),
                            tooltip: '切换站源',
                            icon: Icons.swap_horiz_rounded,
                            onTap: _pickGroup,
                          ),
                        _HeaderIcon(
                          tooltip: '排序与筛选',
                          icon: Icons.tune_rounded,
                          onTap: _chooseCatalogView,
                        ),
                      ],
                    ),
                  ),
                if (!television) _searchPanel(),
                // 三榜 pill 与「最近更新 共 0 部」空区块已移除：前者是无数据的
                // UI 空壳，后者计数写死 0 且与聚合列表无关。首页类型筛选改为
                // AggregatedHomeView 内的动态分类条（跟随站源实际分类）。
                Expanded(
                  child: _feedState.aggregateFirst
                      ? AggregatedHomeView(
                          key: const ValueKey('aggregate-view-tab'),
                          repository: widget.repository,
                          store: widget.store,
                          controller: _aggregate,
                          sources: _allSites(),
                          catalogRevision: _catalogRevision,
                          query: _feedState.submittedQuery,
                        )
                      : _catalog(
                          selectionInBody: desktop || television,
                          showSearch: false,
                        ),
                ),
              ],
            ),
    tabFollow => SavedLibrary(
      key: const ValueKey('saved-tab-follow'),
      repository: widget.repository,
      store: widget.store,
      history: false,
      onOpen: _openDrama,
      onContinue: (drama) => _openDrama(drama, resume: true),
      onDownload:
          widget.repository.supportsDownloads && widget.store.canDownload
          ? (drama) => _openDrama(drama, download: true)
          : null,
    ),
    tabLocal => LocalVideoScreen(
      repository: widget.repository,
      store: widget.store,
      embedded: true,
    ),
    tabMe => MeScreen(
      store: widget.store,
      embedded: true,
      onOpenSettings: _openSettings,
      onOpenFollow: _openFollow,
      onOpenHistory: _openHistory,
      onOpenFavorites: _openFavorites,
    ),
    _ => const SizedBox.shrink(),
  };

  Widget _searchPanel() => CatalogSearchPanel(
    controller: _search,
    groupKey: _group.id,
    hint: _searchHint,
    visible: _feedState.searchVisible,
    autofocus: true,
    suggestions: _searchSuggestions ? widget.repository.suggestions : null,
    onChanged: _searchChanged,
    onCancel: () => unawaited(widget.repository.cancelSuggestions()),
    onSearch: _submitSearch,
    recentSearches: widget.store.recentSearches,
    onClearRecent: () =>
        saveUserChange(context, widget.store.clearRecentSearches),
  );

  Widget _selectionBar({bool safeBottom = true}) {
    final theme = Theme.of(context);
    final count = _selectedDramas.length;
    return Material(
      color: theme.colorScheme.surface,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: SafeArea(
          top: false,
          bottom: safeBottom,
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final summary = Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      count == 0 ? '点选要下载的短剧' : '已选 $count 部',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      count == 0
                          ? '最多 ${BatchDownloads.maxDramas} 部'
                          : '下一步选择分集和画质',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
              final next = FilledButton(
                key: const ValueKey('download-selected-dramas'),
                onPressed: count == 0 ? null : _downloadSelected,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(96, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                child: const Text('下一步'),
              );
              if (constraints.maxWidth < 320 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [summary, const SizedBox(height: 12), next],
                );
              }
              return Row(
                children: [
                  Expanded(child: summary),
                  const SizedBox(width: 16),
                  next,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _televisionGrid(
    List<Drama> items,
    double width, {
    required String key,
    ScrollController? controller,
    Widget? footer,
  }) {
    final columns = ((width - 36) / 150).floor().clamp(1, 8);
    final tileWidth = (width - 36 - (columns - 1) * 14) / columns;
    return RemoteGrid(
      key: ValueKey('tv-grid-$key'),
      itemKeys: items.map((item) => item.id).toList(),
      columns: columns,
      itemExtent: DramaTile.extentFor(context, tileWidth - 14) + 14,
      controller: controller,
      footer: footer,
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 18),
      itemBuilder: (_, index, node, onFocus) => _catalogTile(
        items[index],
        key: ValueKey(items[index].id),
        focusNode: node,
        onFocus: onFocus,
      ),
    );
  }
}

/// 首页头部的小图标按钮。
///
/// 尺寸 36 而不是 IconButton 默认的 48：首页头部只有一行，48 会把搜索框挤窄。
/// 36 仍满足触摸目标下限（设计稿按 8pt 栅格给 36，即 4.5 个单位）。
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(
            icon,
            size: WeftDimens.iconSize,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
