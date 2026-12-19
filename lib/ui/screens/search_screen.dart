import 'package:material_ui/material_ui.dart';

import '../../domain/models.dart';
import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// E4「N/M 个源已返回」聚合状态文案（纯函数，便于单测）。
///
/// `returned` 超过 `total` 时夹到 total，避免出现「6/5」这类越界文案。
String searchSourceStatus(int returned, int total) {
  if (total <= 0) return '等待站源返回';
  final safe = returned.clamp(0, total);
  return '$safe/$total 个源已返回';
}

/// E4 独立搜索屏。
///
/// 顶栏搜索框 + 历史 chip + 聚合状态 + 结果网格，全部经构造参数注入，
/// 与实际搜索 provider 解耦——既有屏仍可用，本屏作为 `WeftRoute.search`
/// 的可达实现，后续把 home_controller 的搜索流程迁进来即可。
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.onSearch,
    required this.onOpenDrama,
    this.recentSearches = const [],
    this.initialQuery = '',
    this.results = const [],
    this.returnedSources = 0,
    this.totalSources = 0,
    this.onClearRecent,
    this.onBack,
    this.embedded = false,
  });

  final Future<List<String>> Function(String)? onSearch;
  final ValueChanged<Drama> onOpenDrama;
  final List<String> recentSearches;
  final String initialQuery;
  final List<Drama> results;
  final int returnedSources;
  final int totalSources;
  final Future<void> Function()? onClearRecent;
  final VoidCallback? onBack;
  final bool embedded;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              WeftDimens.pagePadding,
              WeftDimens.screenTopPad,
              WeftDimens.pagePadding,
              8,
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed:
                      widget.onBack ?? () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autofocus: !widget.embedded,
                    onSubmitted: (value) => widget.onSearch?.call(value.trim()),
                    decoration: InputDecoration(
                      hintText: '搜索剧名',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _controller.clear(),
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerHighest,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(DramaX.rMd),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.totalSources > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                WeftDimens.pagePadding,
                4,
                WeftDimens.pagePadding,
                4,
              ),
              child: Text(
                searchSourceStatus(widget.returnedSources, widget.totalSources),
                style: WeftType.small.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        if (widget.recentSearches.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                WeftDimens.pagePadding,
                8,
                WeftDimens.pagePadding,
                4,
              ),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final keyword in widget.recentSearches)
                    ActionChip(
                      label: Text(keyword),
                      onPressed: () {
                        _controller.text = keyword;
                        widget.onSearch?.call(keyword);
                      },
                    ),
                ],
              ),
            ),
          ),
        if (widget.results.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('输入剧名开始搜索')),
          )
        else
          SliverList.builder(
            itemCount: widget.results.length,
            itemBuilder: (context, index) {
              final drama = widget.results[index];
              return ListTile(
                // 换关键词时整批结果换掉，不给 key 会让水波纹/焦点
                // 跳到别的条目上。
                key: ValueKey('search-result-${drama.id}'),
                leading: Container(
                  width: 52,
                  height: 38,
                  decoration: BoxDecoration(
                    color: DramaX.posterFor(drama.id).first,
                    borderRadius: BorderRadius.circular(DramaX.rSm),
                  ),
                ),
                title: Text(
                  drama.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${drama.episodes} 集 · ${drama.source}'),
                onTap: () => widget.onOpenDrama(drama),
              );
            },
          ),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(body: SafeArea(child: body));
  }
}
