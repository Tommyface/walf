/// E5「我的」页与追剧页的可测纯逻辑。
///
/// 把「今日更新部数」「banner 文案」「宫格入口」抽成纯函数，避免为了测
/// 一个计数去构造真实的 [LocalStore]/[AppRepository]——那些依赖 SharedPreferences
/// 和 isolate 哈希，在 widget 测试里既慢又脆。视觉布局仍由各 widget 负责。

/// 统计「今日更新」部数：已追且 [hasUpdates] 的剧集部数。
///
/// [updates] 传入每部追剧的 hasUpdates 标记序列（由调用方从 follow 状态映射）。
int countTodayUpdates(Iterable<bool> updates) =>
    updates.where((hasUpdate) => hasUpdate).length;

/// banner 文案。如实写「本地比对，无系统推送」，不冒充推送。
String updatesBannerText(int count) => count > 0
    ? '今日更新 $count 部 · 打开后本地比对，无系统推送'
    : '暂无更新 · 打开追剧后本地比对最新集数';

/// 「我的」页 g4 宫格入口的标签（设计稿顺序）。
///
/// 单测据此断言宫格数量与顺序；MeScreen 的宫格也遍历本常量派生，
/// 保证测试契约与真实 UI 同源。已移除「插件中心」「存储与缓存」（收敛到
/// 设置页）与「关于与开源许可」——后者此前未接独立页、点击回退跳设置，
/// 是误导性入口，版本与许可信息已在页脚「版本 x · GPL-3.0」如实展示。
const List<String> profileEntryLabels = <String>[
  '追剧',
  '历史记录',
  '收藏',
  '设置',
];
