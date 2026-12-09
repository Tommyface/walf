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
    tabDiscover => widget.store.sources.isEmpty
        ? StatusPanel(
            icon: Icons.power_off_outlined,
            title: '暂无可用站源',
            message: '请联系管理员，或到「设置 → 播放源插件」导入插件。',
            action: '去导入插件',
            onRetry: _openPlugins,
          )
        : Column(
            children: [
              if (!television && !_selectionMode)
                ScreenHeader(
                  title: '发现',
                  subtitle: widget.store.sources.isEmpty
                      ? '尚未导入站源'
                      : '${widget.store.sources.length} 个站源 · ${_group.name}',
                  actions: [
                    if (_aggregateFirst)
                      AggregateToggleButton(controller: _aggregate),
                  ],
                  padding: EdgeInsets.fromLTRB(
                    WeftDimens.pagePadding,
                    television ? 12 : WeftDimens.screenTopPad,
                    WeftDimens.pagePadding,
                    0,
                  ),
                ),
              if (!television) _searchPanel(),
              Expanded(
                child: _aggregateFirst
                    ? AggregatedHomeView(
                        key: const ValueKey('aggregate-view-tab'),
                        repository: widget.repository,
                        store: widget.store,
                        controller: _aggregate,
                        sources: _allSites(),
                        catalogRevision: _catalogRevision,
                        query: _submittedQuery,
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
        onDownload: widget.repository.supportsDownloads && widget.store.canDownload
            ? (drama) => _openDrama(drama, download: true)
            : null,
      ),
    tabLocal => LocalVideoScreen(
        repository: widget.repository,
        store: widget.store,
        embedded: true,
      ),
    tabMe => MeScreen(
        repository: widget.repository,
        store: widget.store,
        embedded: true,
        onOpenSettings: _openSettings,
        onOpenHistory: () => _changeTab(tabFollow),
        onOpenPlugins: _openPlugins,
      ),
    _ => const SizedBox.shrink(),
  };

  Widget _searchPanel() => CatalogSearchPanel(
    controller: _search,
    groupKey: _group.id,
    hint: _searchHint,
    visible: _searchVisible,
    autofocus: true,
    suggestions: _searchSuggestions ? widget.repository.suggestions : null,
    onChanged: _searchChanged,
    onCancel: () => unawaited(widget.repository.cancelSuggestions()),
    onSearch: _submitSearch,
    recentSearches: widget.store.recentSearches,
    onClearRecent: () => saveUserChange(
      context,
      widget.store.clearRecentSearches,
    ),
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
      itemBuilder: (_, index, node, onFocus) =>
          _catalogTile(items[index], focusNode: node, onFocus: onFocus),
    );
  }
}
