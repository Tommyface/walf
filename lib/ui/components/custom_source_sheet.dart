import 'package:material_ui/material_ui.dart';

import '../../ui/theme/design_tokens.dart';

import '../../domain/custom_source.dart';

/// 添加/编辑自定义站源的底部表单。
///
/// 只支持苹果CMS：基础填名称 + 地址，高级填路由正则与 URL 模板。
/// 默认提供常见苹果CMS 模板的一键填充，降低门槛。
class CustomSourceSheet extends StatefulWidget {
  const CustomSourceSheet({super.key, this.initial});

  final CustomSource? initial;

  /// 以模态底部页方式打开，返回保存后的配置（null 表示取消）。
  static Future<CustomSource?> show(
    BuildContext context, {
    CustomSource? initial,
  }) {
    return showModalBottomSheet<CustomSource>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CustomSourceSheet(initial: initial),
    );
  }

  @override
  State<CustomSourceSheet> createState() => _CustomSourceSheetState();
}

class _CustomSourceSheetState extends State<CustomSourceSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _baseUrl;
  late final TextEditingController _description;

  // 苹果CMS
  late final TextEditingController _detailPattern;
  late final TextEditingController _playPattern;
  late final TextEditingController _detailTpl;
  late final TextEditingController _listTpl;
  late final TextEditingController _searchTpl;

  // 高级选项默认折叠；当前没有展开/收起的写回路径，保持 final。
  final bool _advanced = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.initial;
    _name = TextEditingController(text: s?.name ?? '');
    _baseUrl = TextEditingController(text: s?.baseUrl ?? '');
    _description = TextEditingController(text: s?.description ?? '');

    _detailPattern = TextEditingController(
      text: s?.detailPathPattern.isNotEmpty == true
          ? s!.detailPathPattern
          : r'^/voddetail/([0-9]+)\.html$',
    );
    _playPattern = TextEditingController(
      text: s?.playPathPattern.isNotEmpty == true
          ? s!.playPathPattern
          : r'^/vodplay/[0-9]+-[0-9]+-[0-9]+\.html$',
    );
    _detailTpl = TextEditingController(
      text: s?.detailUrlTemplate.isNotEmpty == true
          ? s!.detailUrlTemplate
          : '{base}/voddetail/{id}.html',
    );
    _listTpl = TextEditingController(
      text: s?.listUrlTemplate.isNotEmpty == true
          ? s!.listUrlTemplate
          : '{base}/vodtype/1-{page}.html',
    );
    _searchTpl = TextEditingController(
      text: s?.searchUrlTemplate.isNotEmpty == true
          ? s!.searchUrlTemplate
          : '{base}/search?wd={query}&page={page}',
    );
  }

  @override
  void dispose() {
    for (final c in [
      _name, _baseUrl, _description, _detailPattern, _playPattern,
      _detailTpl, _listTpl, _searchTpl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyTemplate(int index) {
    // 常见苹果CMS 路由模板，减少手工填写。
    const templates = [
      {
        'name': '常规 (voddetail/vodplay)',
        'detail': r'^/voddetail/([0-9]+)\.html$',
        'play': r'^/vodplay/[0-9]+-[0-9]+-[0-9]+\.html$',
        'detailUrl': '{base}/voddetail/{id}.html',
        'list': '{base}/vodtype/1-{page}.html',
        'search': '{base}/search?wd={query}&page={page}',
      },
      {
        'name': '花生 (zywview/zywplay)',
        'detail': r'^/zywview/([0-9]+)\.html$',
        'play': r'^/zywplay/[0-9]+-[0-9]+-[0-9]+\.html$',
        'detailUrl': '{base}/zywview/{id}.html',
        'list': '{base}/zywtype/27.html',
        'search': '{base}/search.html?searchtype=1&searchword={query}',
      },
      {
        'name': 'vod (play/id/sid/nid)',
        'detail': r'^/vod/detail/id/([0-9]+)\.html$',
        'play': r'^/vod/play/id/[0-9]+/sid/[0-9]+/nid/[0-9]+\.html$',
        'detailUrl': '{base}/vod/detail/id/{id}.html',
        'list': '{base}/vod/type/id/1/page/{page}.html',
        'search': '{base}/vod/search/wd/{query}/page/{page}.html',
      },
    ];
    final t = templates[index];
    setState(() {
      _detailPattern.text = t['detail']!;
      _playPattern.text = t['play']!;
      _detailTpl.text = t['detailUrl']!;
      _listTpl.text = t['list']!;
      _searchTpl.text = t['search']!;
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final cfg = CustomSource(
      id: widget.initial?.id ?? '',
      name: _name.text.trim(),
      description: _description.text.trim(),
      baseUrl: _baseUrl.text.trim(),
      detailPathPattern: _detailPattern.text.trim(),
      playPathPattern: _playPattern.text.trim(),
      detailUrlTemplate: _detailTpl.text.trim(),
      listUrlTemplate: _listTpl.text.trim(),
      searchUrlTemplate: _searchTpl.text.trim(),
    );
    final problem = cfg.validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(cfg);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.initial == null ? '添加自定义站源' : '编辑自定义站源',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  '苹果CMS 站点，配置保存在本机，无需重新构建 App。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                _field(_name, '名称', hint: '如：我的短剧站'),
                const SizedBox(height: 12),
                _field(
                  _baseUrl,
                  '站点地址',
                  hint: 'https://example.com',
                  keyboard: TextInputType.url,
                ),
                const SizedBox(height: 12),
                _field(_description, '备注（可选）'),
                const SizedBox(height: 16),
                _maccmsSection(),
                const SizedBox(height: 12),
                ExpansionTile(
                  initiallyExpanded: _advanced,
                  title: const Text('高级选项'),
                  children: [
                    _field(_playPattern, '播放页 path 正则'),
                    const SizedBox(height: 8),
                    _field(_searchTpl, '搜索 URL 模板'),
                    const SizedBox(height: 8),
                    const Text(
                      '搜索模板留空时该源只能翻目录，无法在线搜索。',
                      style: TextStyle(fontSize: 12, color: DramaX.cta),
                    ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: DramaX.warn)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _save,
                  child: const Text('保存并启用'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _maccmsSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Text('路由模板：'),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < 3; i++)
                  OutlinedButton(
                    onPressed: () => _applyTemplate(i),
                    child: Text(['常规', '花生', 'vod'][i]),
                  ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _field(_detailPattern, '详情页 path 正则（必填）', hint: r'^/voddetail/([0-9]+)\.html$'),
      const SizedBox(height: 10),
      _field(_detailTpl, '详情页 URL 模板', hint: '{base}/voddetail/{id}.html'),
      const SizedBox(height: 10),
      _field(_listTpl, '目录 URL 模板', hint: '{base}/vodtype/1-{page}.html'),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboard,
  }) => TextFormField(
    controller: controller,
    keyboardType: keyboard,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      border: const OutlineInputBorder(),
    ),
    validator: (v) {
      if (label.contains('必填') && (v == null || v.trim().isEmpty)) {
        return '此项必填';
      }
      return null;
    },
  );
}
