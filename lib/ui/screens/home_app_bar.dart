part of 'home_screen.dart';

/// 首页 AppBar：站源切换、搜索、榜单、投屏与「更多」菜单。
///
/// 抽成独立方法只为控制单文件长度；这里只读状态、只构建 widget，
/// 不含任何生命周期钩子，因此可安全放进 extension。
extension _HomeAppBar on _HomeScreenState {
  PreferredSizeWidget? _buildAppBar({
    required List<SourceGroup> sourceGroups,
    required bool television,
    required double maxWidth,
  }) {
    // 设计稿首页没有 AppBar：内容从搜索框开始，站源切换与筛选收进
    // 搜索框右侧的一排小图标。电视端与其它 Tab 仍保留 AppBar——
    // 遥控需要明确的焦点行，二级页需要返回按钮。
    if (_tab == 0 && !television && !_feedState.selectionMode) return null;
    return AppBar(
        toolbarHeight: television ? 64 : null,
        titleSpacing: 12,
        title: _feedState.selectionMode
            ? const Text(
                '选择短剧',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : _tab == 0
            ? PopupMenuButton<SourceGroup>(
                key: const ValueKey('source-switch'),
                tooltip: '切换站源',
                enabled: sourceGroups.length > 1,
                onSelected: _changeGroup,
                itemBuilder: (_) => [
                  for (final group in sourceGroups)
                    PopupMenuItem(
                      value: group,
                      child: Row(
                        children: [
                          Expanded(child: Text(group.name)),
                          if (group.id == _group.id)
                            const Icon(Icons.check_rounded, size: 20),
                        ],
                      ),
                    ),
                ],
                child: SizedBox(
                  height: 48,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _group.name,
                        style: WeftType.title.copyWith(
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface,
                        ),
                      ),
                      if (sourceGroups.length > 1)
                        const Icon(
                          Icons.expand_more_rounded,
                          size: 18,
                        ),
                    ],
                  ),
                ),
              )
            : const Text(appName),
        actions: [
          if (_feedState.selectionMode) ...[
            TextButton(
              key: const ValueKey('clear-catalog-selection'),
              onPressed: _selectedDramas.isEmpty
                  ? null
                  : () {
                      _selectedDramas.clear();
                      _feed.patch(selectionMode: false);
                    },
              child: const Text('清空'),
            ),
            TextButton(
              key: const ValueKey('cancel-catalog-selection'),
              onPressed: _cancelSelection,
              child: const Text('取消'),
            ),
          ] else ...[
            if (_tab == 1)
              IconButton(
                key: const ValueKey('follow-lan-sync'),
                tooltip: '追剧同步',
                onPressed: () => openLanSync(context),
                icon: const Icon(Icons.sync_rounded),
              ),
            if (_tab == 0) ...[
              if (!_feedState.showRecommendations)
                IconButton(
                  tooltip:
                      '排序与筛选 · ${widget.store.catalogView.sort.label}',
                  onPressed: _chooseCatalogView,
                  color:
                      widget.store.catalogView.sort !=
                              CatalogSort.source ||
                          widget.store.catalogView.release.isNotEmpty
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  icon: const Icon(Icons.sort_rounded),
                ),
              if (_tab == tabDiscover && _feedState.aggregateFirst) ...[
                AggregateSourcePickerButton(
                  controller: _aggregate,
                  sources: widget.store.sources,
                  isAdult: _aggregate.adultView,
                ),
                AggregateToggleButton(controller: _aggregate),
              ],
              IconButton(
                key: const ValueKey('open-rankings'),
                tooltip: '榜单',
                onPressed: widget.store.sources.isEmpty
                    ? null
                    : _openRankings,
                icon: const Icon(Icons.leaderboard_outlined),
              ),
              // v5.1：投屏 / 设备互联入口，复用现成的 LAN 同步能力。
              IconButton(
                key: const ValueKey('open-cast'),
                tooltip: '投屏 / 设备互联',
                onPressed: () => openLanSync(context),
                icon: const Icon(Icons.cast_rounded),
                color: DramaX.brand,
              ),
              if (!_feedState.showRecommendations &&
                  widget.store.canDownload &&
                  widget.repository.supportsDownloads)
                IconButton(
                  key: const ValueKey('select-catalog-dramas'),
                  tooltip: '多选下载',
                  onPressed: () => _feed.patch(selectionMode: true),
                  icon: const Icon(Icons.checklist_rounded),
                ),
              IconButton(
                key: const ValueKey('toggle-search'),
                tooltip: _feedState.searchVisible ? '收起搜索' : '搜索',
                icon: Icon(
                  _feedState.searchVisible
                      ? Icons.search_off_rounded
                      : Icons.search_rounded,
                ),
                onPressed: _toggleSearch,
              ),
            ],
            if (_tab == 0 &&
                !_feedState.showRecommendations &&
                maxWidth >= 400)
              RefreshAction(
                key: const ValueKey('catalog-refresh'),
                loading:
                    _feedState.loading ||
                    _feedState.loadingMore ||
                    _feedState.categoriesLoading ||
                    _group.sources.any(
                      (source) => _updater.busy(source.id),
                    ),
                tooltip: '更新剧库',
                onPressed: widget.store.sources.isEmpty
                    ? null
                    : _refreshCatalog,
              ),
            PopupMenuButton<String>(
              tooltip: '更多',
              onSelected: (value) {
                if (value == 'update') {
                  _refreshCatalog();
                } else if (value == 'aggregate') {
                  _setAggregateFirst(!_feedState.aggregateFirst);
                } else if (value == 'sources') {
                  _manageSources();
                } else if (value == 'settings') {
                  Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) => SettingsScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  );
                } else if (value == 'users') {
                  Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) =>
                          ProfilesScreen(store: widget.store),
                    ),
                  );
                } else if (value == 'display') {
                  _chooseDisplayMode();
                } else if (value == 'about') {
                  showAboutDialog(
                    context: context,
                    applicationName: appName,
                    applicationVersion: AppLayout.versionOf(context),
                    applicationIcon: const Icon(
                      Icons.play_circle_filled_rounded,
                      size: 48,
                      color: Color(0xFFFF765F),
                    ),
                    children: [
                      const Text('独立运行，打开即可浏览和播放。观看记录与追剧收藏保存在当前设备。'),
                    ],
                  );
                }
              },
              itemBuilder: (_) => [
                if (_tab == 0 &&
                    !_feedState.showRecommendations &&
                    maxWidth < 400)
                  PopupMenuItem(
                    value: 'update',
                    enabled:
                        widget.store.sources.isNotEmpty &&
                        !_group.sources.any(
                          (source) => _updater.busy(source.id),
                        ),
                    child: const Text('更新剧库'),
                  ),
                if (_tab == tabDiscover && !_feedState.aggregateFirst)
                  const PopupMenuItem(
                    value: 'aggregate',
                    child: Text('切换到同名合并'),
                  ),
                if (widget.repository.supportsSourceManagement)
                  const PopupMenuItem(
                    value: 'sources',
                    child: Text('站源管理'),
                  ),
                const PopupMenuItem(
                  value: 'users',
                  child: Text('用户管理'),
                ),
                const PopupMenuItem(
                  value: 'settings',
                  child: Text('设置与备份'),
                ),
                const PopupMenuItem(
                  value: 'display',
                  child: Text('界面模式'),
                ),
                const PopupMenuItem(
                  value: 'about',
                  child: Text('关于$appName'),
                ),
              ],
            ),
          ],
          const SizedBox(width: 8),
        ],
    );
  }
}
