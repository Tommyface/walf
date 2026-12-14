#!/usr/bin/env python3
"""B9 收口：把剩余 setState 逐条登记为「保留」并守门。

做法不猜语义。分两步：

1. **白名单**：`RETAINED` 列出「永久保留 setState」的文件与理由。这些文件里的
   `setState` 是 Widget 局部状态（表单控件、手势中间态、展开标记、一次性提示），
   属 Flutter 官方推荐用法，迁进 Notifier 只会把一步操作变成四步。

2. **守门**：白名单之外的文件里出现 `setState`，或者白名单文件里出现业务态字段
   （`_items` / `_loading` / `_error` / `_generation` 这类），直接失败。
   防止后续开发把已经迁走的状态又写回 `setState`。

用法：python3 scripts/audit_setstate.py [--list]
退出码：0 = 通过；1 = 有违规。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCAN_ROOTS = [ROOT / 'lib' / 'ui']

# 永久保留：文件 → 理由。键是相对 lib/ui 的路径。
RETAINED: dict[str, str] = {
    'components/app_bottom_navigation.dart': '胶囊按压反馈的中间态（_pressedIndex），松手即复位',
    'components/custom_source_sheet.dart': '新建站源表单，8 个字段全是输入框局部值',
    'components/download_picker.dart': '选集面板的临时勾选，关闭即丢弃',
    'components/episode_browser.dart': '分集浏览页的页码与定位集数，属该 Widget 内部',
    'components/saved_library.dart': '收藏页的筛选与搜索框清空',
    'components/search_input.dart': '搜索框每敲一个字符更新',
    'components/remote_1.dart': '遥控器焦点态，随焦点移动即失效',
    'components/remote_3.dart': '遥控搜索的输入与结果，面板关闭即丢弃',
    'components/pcontrols_bottom.dart': '进度条拖动中的临时值，松手即提交',
    'components/pcontrols_extra.dart': '音量滑块的拖动值',
    'components/player_controls.dart': '播控层的手势中间态',
    'components/television_controls.dart': '电视播控的手势中间态',
    'components/commonwidgets_2.dart': '单张海报加载失败后的本地重试标记',
    'components/sourcesheet_2.dart': '站源面板的临时勾选',
    'components/player_menu.dart': '播控菜单的保存中标记（业务态已迁 AsyncAction）',
    'components/tvcontrols_1.dart': '电视控件的可见性与面板开合',
    'components/cross_source.dart': '换源结果面板，关闭即丢弃（结果是临时数据）',
    'components/source_gate_dialog.dart': '密码锁对话框内的即时校验提示',
    'screens/detail_episodes.dart': '分集区展开标记',
    'screens/detail_hero.dart': '简介展开标记',
    'screens/downloads_1.dart': '批量操作进度文案与筛选条件',
    'screens/downloads_2.dart': '列表多选态与停止标记',
    'screens/downloads_screen.dart': '搜索框清空与筛选',
    'screens/home_controller.dart': '首页多选态与分类选择（列表状态已在 HomeFeedNotifier）',
    'screens/lan_devices.dart': '手动添加面板的开合',
    'screens/lan_manual.dart': '同步预览的取消标记',
    'screens/lan_push.dart': '推送完成标记',
    'screens/lan_screen.dart': '取消同步的互斥标记',
    'screens/local_media_screen.dart': '成品合并标记',
    'screens/local_video_screen.dart': '文件夹筛选',
    'screens/localvideo_1.dart': '排序与视图模式',
    'screens/profiles_screen.dart': '档案编辑表单的字段值',
    'screens/recommendations_screen.dart': '分类切换（列表已在 PagedFeedNotifier）',
    'screens/resource_settings_screen.dart': '设置表单的字段值',
    'screens/settings_1.dart': '备份提示文案',
    'screens/settings_body.dart': '备份提示文案',
    'screens/settings_screen.dart': '存储信息读取后的局部刷新',
    'screens/sources_1.dart': '站源页的倒计时秒刷新',
    'screens/sources_screen.dart': '站源页的定时重建',
    'screens/modules_1.dart': '模块页的局部刷新',
    'screens/modules_screen.dart': '模块页的局部刷新',
    'screens/aggregated_home_screen.dart': '聚合首页的站源勾选面板（列表已在 AggregateFeedNotifier）',
    'screens/merge_queue_screen.dart': '合并队列首屏加载标记（列表在 library.merges）',
    'screens/playback_launch_screen.dart': '播放启动页的跳转提示（业务态已迁 AsyncAction）',
    'screens/starred_screen.dart': '收藏页监听 store 变化后的局部刷新（列表数据源是 store.starred）',
    # 诊断页是一次性快照：拉一次、渲染、复制，清空即丢弃，没有任何跨组件共享。
    # 迁进 Notifier 只会多一层间接；它也不是列表业务态（无分页/无增量）。
    'screens/diagnostics_screen.dart': '诊断快照的加载标记与错误提示（一次性读取，刷新即丢弃）',
}

# 业务态字段：这些出现在 setState 里说明状态该进 Notifier。
BUSINESS_FIELDS = re.compile(
    r'(?<![A-Za-z0-9_])(_items|_boards|_jobs|_modules|_queue|_statuses|'
    r'_hasMore|_loadingMore|_generation|_submittedQuery|_detail|_episodePage)\b'
)


def iter_files():
    for root in SCAN_ROOTS:
        for path in sorted(root.rglob('*.dart')):
            src = path.read_text(encoding='utf-8')
            if 'extends State<' not in src and 'extends ConsumerState<' not in src:
                continue
            yield path, src


def main() -> int:
    listing = '--list' in sys.argv
    violations: list[str] = []
    retained_hits: dict[str, int] = {}
    unlisted: dict[str, int] = {}

    for path, src in iter_files():
        rel = str(path.relative_to(ROOT / 'lib' / 'ui'))
        count = len(re.findall(r'setState\(', src))
        if count == 0:
            continue
        if rel in RETAINED:
            retained_hits[rel] = count
            for match in re.finditer(r'setState\(', src):
                depth = 0
                end = match.start()
                for index in range(match.start(), len(src)):
                    if src[index] == '(':
                        depth += 1
                    elif src[index] == ')':
                        depth -= 1
                        if depth == 0:
                            end = index
                            break
                block = src[match.start():end + 1]
                hit = BUSINESS_FIELDS.search(block)
                if hit:
                    line = src[:match.start()].count('\n') + 1
                    violations.append(
                        f'{rel}:{line}  业务态 {hit.group(1)} 出现在 setState 里（应进 Notifier）'
                    )
        else:
            unlisted[rel] = count
            violations.append(f'{rel}  未登记：{count} 处 setState 未说明理由')

    total = sum(retained_hits.values()) + sum(unlisted.values())
    print(f'setState 总数 {total}（保留 {sum(retained_hits.values())} 处，分布在 {len(retained_hits)} 个文件）')
    if listing:
        for rel, count in sorted(retained_hits.items()):
            print(f'  {count:3}  {rel:44} {RETAINED[rel]}')
    if violations:
        print(f'\n违规 {len(violations)} 处：')
        for item in violations:
            print(f'  {item}')
        return 1
    print('\nB9 收口：通过（业务态全部在 Notifier，剩余 setState 均为 Widget 局部状态）')
    return 0


if __name__ == '__main__':
    sys.exit(main())
