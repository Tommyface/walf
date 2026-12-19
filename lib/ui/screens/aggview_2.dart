part of 'aggregated_home_screen.dart';

extension Aggview2 on _AggregatedHomeViewState {
  Widget _body(ThemeData theme) {
    // 有缓存卡就直接铺出来，加载指示放顶部细条，不再整屏转圈。
    if (_loading && _items.isEmpty) {
      // 首屏等各站源返回时铺骨架屏。聚合要跑几十个源、耗时以分钟计，
      // 整屏转圈会让用户以为卡死；骨架屏至少先把版式立起来。
      //
      // 外面套一层可滚动壳：骨架本身是 NeverScrollableScrollPhysics，
      // 直接返回的话外层 RefreshIndicator 收不到下拉通知，加载态下
      // 就彻底没法重新拉取了。SizedBox 高度取视口高度，让壳正好一屏。
      return LayoutBuilder(
        builder: (context, constraints) {
          final pad = constraints.maxWidth >= 900 ? 24.0 : 14.0;
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: constraints.maxHeight,
              child: DramaGridSkeleton(padding: pad),
            ),
          );
        },
      );
    }
    if (_error.isNotEmpty && _items.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          Text('聚合加载失败：$_error', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Center(
            child: FilledButton(
              onPressed: () => _load(),
              child: const Text('重试'),
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_warning.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40, bottom: 8),
              child: Text(
                _warning,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          SizedBox(height: _warning.isNotEmpty ? 12 : 60),
          Text(
            widget.query.isNotEmpty
                ? '没有找到与「${widget.query}」相关的作品，换个关键词试试。'
                : _ctl.adultView
                    ? '成人视图下暂无内容，检查成人站源是否已安装启用。'
                    : '当前分类下暂无内容，换一个分类或下拉刷新。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = constraints.maxWidth >= 900 ? 24.0 : 14.0;
        return CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // 搜索进度：Go 侧在聚合时统计「成功返回的源数 / 总源数」。
            // 只在有搜索词时显示——浏览目录时用户不关心这个数字。
            if (widget.query.isNotEmpty &&
                _state.totalSources > 0 &&
                !_state.loading)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(padding, 6, padding, 0),
                  child: Text(
                    '${_state.succeededSources}/${_state.totalSources} 个源已返回',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            // 边到边铺卡时的实时进度：50 个源要跑几分钟，
            // 没有这一行用户只会看到列表慢慢变长却不知道还要等多久。
            if (_state.streaming && _state.progress.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(padding, 6, padding, 0),
                  child: Row(
                    children: [
                      const RepaintBoundary(
                        child: SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '正在加载 ${_state.progress} 个源',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_warning.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(padding, 8, padding, 0),
                  child: Text(
                    _warning,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padding, 12, padding, 16),
              sliver: SliverGrid(
                gridDelegate: dramaXGridDelegate(
                  context,
                  constraints.maxWidth - 2 * padding,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = _items[index];
                  if (item.sources.isEmpty) return const SizedBox.shrink();
                  return DramaXCard(
                    key: ValueKey('aggregate-card-${item.key}'),
                    drama: item.sources.first.toDrama(item.title),
                    repository: widget.repository,
                    onTap: () => _openItem(item),
                    sourceCount: item.sourceCount,
                    badge: ContentKind.labels[item.contentKind],
                  );
                },
                  childCount: _items.length,
                  addAutomaticKeepAlives: false,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                // 胶囊改用 overlay 浮在内容之上，末尾留 104（=screenBottomPad）
                // 保证末行不被遮住。
                padding: const EdgeInsets.only(bottom: 104),
                child: Center(
                  child: _loadingMore
                      ? const CircularProgressIndicator()
                      : _hasMore
                      ? OutlinedButton.icon(
                          onPressed: () => _load(more: true),
                          icon: const Icon(Icons.expand_more),
                          label: const Text('加载更多'),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
