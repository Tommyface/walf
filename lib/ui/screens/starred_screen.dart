import 'package:material_ui/material_ui.dart';

import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../repository/app_repository.dart';
import '../components/app_layout.dart';
import '../components/widgets.dart';

/// 独立的「收藏」页：手动星标的剧，与追剧（更新提醒）分开。
/// 作为 push 出来的独立页，带 AppBar 提供系统返回键（修复此前切 Tab 返回退出 App）。
class StarredScreen extends StatefulWidget {
  const StarredScreen({
    super.key,
    required this.store,
    required this.repository,
    required this.onOpen,
  });

  final LocalStore store;
  final AppRepository repository;
  final ValueChanged<Drama> onOpen;

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _remove(Drama drama) async {
    await widget.store.removeStar(drama.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已取消收藏「${drama.title}」')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.store.starredDramas;
    return Scaffold(
      appBar: AppBar(title: const Text('收藏')),
      body: items.isEmpty
          ? const StatusPanel(
              title: '还没有收藏',
              message: '在剧集详情里点「收藏」，把喜欢的剧存到这里。',
              icon: Icons.star_border_rounded,
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                const padding = 16.0;
                return CustomScrollView(
                  key: const PageStorageKey('starred-grid'),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        padding,
                        padding,
                        padding,
                        20,
                      ),
                      sliver: SliverGrid(
                        gridDelegate: dramaGridDelegate(
                          context,
                          constraints.maxWidth - 2 * padding,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, index) => DramaTile(
                            key: ValueKey('starred-${items[index].id}'),
                            drama: items[index],
                            repository: widget.repository,
                            onTap: () => widget.onOpen(items[index]),
                            onLongPress: () => _remove(items[index]),
                          ),
                          childCount: items.length,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
