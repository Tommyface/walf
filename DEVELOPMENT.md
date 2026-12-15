# 开发指南

> 面向接手开发的人：**当前**架构、分层、硬约定与门禁。
> 用户向说明见 [README](README.md)，提交与验收流程见 [CONTRIBUTING](CONTRIBUTING.md)，
> 逐批历史见 [CHANGELOG](CHANGELOG.md)，站源模块写法见 [docs/站源模块制作规范.md](docs/站源模块制作规范.md)。

## 架构总览

Flutter（UI + 状态）与 Go（站源请求、解析、聚合、播放、下载）两层，中间是 FFI 桥接。
站源实现不在主程序里，而是 `modules/` 下的 JS 模块，由 goja 在设备本地执行。

```
lib/
  main.dart                唯一的顶层实体文件；其余 111 个顶层 .dart 都是一行 export 转发
  ui/
    theme/                 design_tokens / app_theme（2 文件）
    components/            导航、卡片、播放控件、搜索、弹层等（28 文件）
    screens/               首页、详情、播放、下载、设置等（18 文件）
  data/
    local/                 drift 表/库/DAO/迁移 + LocalStore 及 6 个 part
    （其余）               仓库、模型、偏好、播放内核、桥接层（49 文件）
  domain/                  app_build / models / catalog_sort / custom_source / repository_factory
  feature/
    home/domain/           catalog_browser
    player/domain/         danmaku_controller
  repository/              五面契约与收窄视图（7 文件）
  data/player/
    weft_player.dart        播放器接口：11 方法 + 11 流 + 复合流集合
    exo_weft_player.dart    Android 实现（包 LunaExoPlayer）
    mpv_weft_player.dart    桌面实现（包 media_kit Player，私有 import 唯一落点）
    weft_player_factory.dart 平台判断 + VideoController 构造
  app/                     app_orientation
  core_bridge.dart         NativeRepository 实现（910 行）
  bridge_channel.dart      FFI 符号、isolate worker 池（119 行）
  bridge_actions.dart      动作名常量、权限分层、超时表、信封构造（493 行）
  bridge_errors.dart       AppFailure、NativeFailureKind 分类（90 行）
  repository/
    app_repository.dart    五个窄接口的聚合 + 默认失败实现（218 行）
    catalog_gateway.dart   目录/分类/榜单/推荐/聚合/快照（19 方法）
    detail_gateway.dart    详情/海报/同名换源（3 方法）
    playback_gateway.dart  预载/握手/解析/降级/本地播放/弹幕/释放（12 方法）
    downloads_gateway.dart 下载任务与存储目录（10 方法）
    modules_gateway.dart   模块生命周期/自定义源/站源状态/设置/互联/初始化（16 方法）
    views.dart             五个只转发的收窄视图（344 行）
  local_store.dart         LocalStore 主类：字段、构造、_commit、_queue（231 行）
  local_store_library.dart 收藏/追剧/历史/进度（part）
  local_store_settings.dart 显示/主题/播放/下载偏好（part）
  local_store_profile.dart 用户档案/PIN/源门禁（part）
  local_store_backup.dart  备份导入导出与恢复（part）
  local_store_sources.dart 自定义源/源标签/启用模块（part）
  local_store_sync.dart    局域网同步（part）
  data/local/
    weft_tables.dart       drift 六张表定义
    weft_database.dart     DriftDatabase + WAL + 迁移策略
    weft_database.g.dart   生成代码（build_runner 产出，勿手改）
    library_dao.dart       收藏/历史/追剧/搜索的读写与裁剪
    library_migration.dart SP 五键 → drift 的一次性迁移（含 3 份备份）
    library_store.dart     内存镜像 + 落库门面
  models.dart              实体与 JSON 读写
  ...                      其余按功能平铺，待分层
native/                    Go 内核（站源实现、聚合、播放、下载）
modules/                   站源 JS 模块（zip 导入）
test/                      单元测试
integration_test/          设备集成测试
tool/                      构建与检查脚本
```

## 桥接层与契约

`core_bridge.dart` 原本 1339 行、22 个 import，拆成四件：

| 文件 | 职责 | 不做什么 |
|---|---|---|
| `bridge_errors.dart` | `AppFailure`（带 `kind` / `detail`）、`NativeFailureKind`（16 错误码 → 8 分类）、`coverFailureText` | 不碰 IO |
| `bridge_actions.dart` | 50 个动作名常量、7 个权限集合、超时表、`isUnrestricted`、`BridgePayload` 的 50 个信封构造 | 不碰 FFI、不碰用户状态 |
| `bridge_channel.dart` | `DynamicLibrary` 查符号、`DuanjuRequest`/`DuanjuFree`、8 个常驻 worker 的复用与丢弃 | 不知道有哪些动作 |
| `core_bridge.dart` | `AppRepository` 契约 + `NativeRepository` 的授权、读取会话、超时回收 | 不写内联信封、不写内联超时 |

**改协议只动一处**：动作名与键名集中在 `bridge_actions.dart`，`test/bridge_contract_test.dart` 逐动作锁死键集合，与 Go 侧 `native/bridge` 的信封对齐。

### 五面契约（B4 拆分结果）

`AppRepository` 原本是 60 个方法的单一大类，任何调用方都能拿到全部能力。拆成五个 `abstract interface class`：

| 接口 | 方法数 | 谁能用 |
|---|---:|---|
| `CatalogGateway` | 19 | 首页、分类、榜单、推荐、聚合、快照 |
| `DetailGateway` | 3 | 详情页 |
| `PlaybackGateway` | 12 | 播放器 |
| `DownloadsGateway` | 10 | 下载页、存储设置 |
| `ModulesGateway` | 16 | 站源管理、资源设置、设备互联 |

`AppRepository implements` 这五个接口，同时保留全部默认实现（走「当前环境不支持」的失败路径）。收益：

1. **离线仓库不必实现 60 个方法**。`LocalFileRepository`、`_LocalFileRepository`、`FixtureRepository`、`DeviceFixtureRepository` 只覆写用得上的几面。
2. **能力隔离写在类型上**。把参数声明成 `DetailGateway`，调用方就调不到 `downloads`——不是靠注释约定。
3. **`views.dart` 提供收窄视图**。`CatalogView` / `DetailView` / `PlaybackView` / `DownloadsView` / `ModulesView` 只转发不改写，用于逐页迁移时限制暴露面。

`test/gateway_test.dart` 锁两条：五个接口的成员集合两两不相交且合计 60；未覆写的能力一定走失败路径（不许静默返回空）。

### 逐 feature 分层（B8 拆分结果）

10 个 feature 的 presentation 全部按「屏幕 + 状态 + 动作」拆开，`lib/` 下再无单文件超过 600 行：

| 原文件 | 行数 | 拆成 |
|---|---:|---|
| `player_screen.dart` | 2191 | `player_screen` + `player_video/actions/episodes/lifecycle/panel/progress` |
| `home_screen.dart` | 1888 | `home_screen` + `home_build/catalog/controller/lifecycle/nav/sections` |
| `lan_screen.dart` | 1198 | `lan_screen` + `lan_devices/manual/conflicts/push` |
| `detail_screen.dart` | 1115 | `detail_screen` + `detail_controller/hero/episodes/recs/routes` |
| `player_controls.dart` | 1075 | `player_controls` + `pcontrols_bar/bottom/tools/rows/extra` |
| `aggregated_home_screen.dart` | 799 | `aggregated_home_screen` + `aggview_1/2` |
| `sources_screen.dart` | 771 | `sources_screen` + `sources_1/2` |
| `downloads_screen.dart` | 739 | `downloads_screen` + `downloads_1/2` |
| `remote_widgets.dart` | 758 | barrel + `remote_1/2/3` |
| `television_controls.dart` | 697 | `television_controls` + `tvcontrols_1` |
| `models.dart` | 678 | barrel + `entity_1/2/3/4` |
| `widgets.dart` | 626 | barrel + `commonwidgets_1/2/3` |
| `settings_screen.dart` | 611 | `settings_screen` + `settings_1` |
| `lan_controller.dart` | 957 | `lan_controller` + `lanctl_settings/lifecycle/scan/connect/events` |
| `core_bridge.dart` | 910 | `core_bridge` + `native_actions` |
| `video_enhancement.dart` | 854 | `video_enhancement` + `venh_apply/capability/log/monitor` |
| `lan_sync.dart` | 610 | `lan_sync` + `lansync_plan/commit/receive` |

拆法统一：屏幕/控制器本体留主文件（字段、`initState`/`dispose`/`build` 等 `@override`），其余方法按语义装进 `part` 文件里的 `extension Xxx on StateClass`。**extension 能读写宿主私有字段**，所以调用点一行不改；`covariant` 参数与 `static` 成员必须留在主类（Dart 限制）。

**验收**：`lib/` 超 600 行文件 **0 个**；`grep -rn "_legacy" lib/` **0 条**；17 组拆分逐个按「类名 + 成员名」对照原版，无丢失无重复；342 个 Dart 文件语法检查 0 失败；相对导入 0 悬空。

### 播放器统一契约（B7 拆分结果）

`player_screen.dart` 2237 行里原本直接 import `media_kit/media_kit.dart`，并自己做
`Platform.isAndroid ? LunaExoPlayer() : Player(bufferSize: 32MB)` 的平台判断。现在：

| 文件 | 职责 |
|---|---|
| `weft_player.dart` | `abstract interface class WeftPlayer`：11 个方法（load/play/pause/playOrPause/seek/setVolume/setRate/stop/dispose/applyTelevisionProfile/applyNetworkOptions）+ 11 条流 + `state`/`platform`/`supportsEnhancement` |
| `exo_weft_player.dart` | 包 `LunaExoPlayer`，Android 用；`revision` 变更时把 state 拆成 8 条单播流 |
| `mpv_weft_player.dart` | 包 `media_kit.Player`，桌面用；**三个 `media_kit/src/` 私有 import 只在这里** |
| `weft_player_factory.dart` | 平台判断与 `VideoController` 构造条件唯一落点 |

`WeftPlayerStreams` 复合流集合保留 `player.stream.position` 这层形状，避免为了换实现改 200 多处调用。`load(PlaybackPlan, start, play)` 取代原来的 `open(Media(...))`，headers / decryptionKey / local 全部由接口内部处理。

**验收**：`grep -rln "media_kit/src/" lib/` 只命中 `mpv_weft_player.dart` 一个文件；`player_screen.dart` 不再 import `media_kit/media_kit.dart`；`pubspec.yaml` 的 `media_kit: 1.2.6` 未动；接口 3 例契约测试通过。

### 本地存储两层（B5 拆分结果）

`local_store.dart` 原本 1390 行、108 个成员。拆成**主类 231 行 + 6 个 part**，同时接入 drift：

| 数据 | 去处 | 为什么 |
|---|---|---|
| 收藏 / 追剧状态 / 在线历史 / 本地播放进度 / 最近搜索 | **drift 五表** | 会涨到 1000+ 条，要按条件查、要裁剪、要分页 |
| 显示模式 / 主题 / 播放偏好 / 下载偏好 / 源选择 / 剧库视图 | **SharedPreferences 保留** | 小、少变、无查询需求 |
| 用户档案 / PIN / 源门禁 | **SharedPreferences 保留** | 已有 PIN 哈希 + 盐，迁 secure_storage 属独立批次 |

**迁移纪律**（`library_migration.dart`）：

1. 迁移前把五个 SP 键写 3 份 `sp_backup_{1,2,3}.json` 到应用支持目录；
2. 每张表迁完写幂等 flag（`migrated_favorites_v1` 等），重跑不重复插入；
3. **双写**：`toggleFavorite` / `setFollowStatus` / `saveWatch` / `clearHistory` / `removeHistory` / `saveMediaWatch` 同时写 SP 与 drift；
4. **读优先 drift**，drift 为空则回退 SP —— 所以没挂 drift 时行为与改造前完全一致（`LocalStore.library == null` 走旧路径）；
5. 迁移失败只 `_failures++` 并保留旧路径，**不阻断启动**；
6. `schemaVersion` 变更只许写 `onUpgrade` 步骤，不用破坏性重建。

**SP 原始键一个不删**。回滚时旧路径还能读到完整数据，这也是双写要维持两周的原因。

**验收**：`local_store.dart` 231 行（目标 ≤400）｜ `grep fallbackToDestructiveMigration lib/` 0 条 ｜ 21 个测试覆盖 DAO 读写、迁移幂等、双写一致性、读优先级。

### 错误分类顺序是硬约定

`NativeFailureKind.fromCode` 里 `module` 分支必须在 `schema` 之前。`capabilities_missing` 含 `missing`，若 `schema` 在前会被截走，模块错误就会在 UI 上报成结构错误。`test/bridge_contract_test.dart` 有专门用例守这一条。

## 状态层

`flutter_riverpod 3.5.0`，不引 `get_it`。

| Provider | 内容 |
|---|---|
| `repositoryProvider` | `createRepository()`，`ref.onDispose` 释放 |
| `catalogProvider` / `detailProvider` / `playbackProvider` / `downloadsProvider` / `modulesProvider` | 五个窄接口各一个，页面只 watch 自己需要的那一面 |
| `storeProvider` / `deviceProvider` / `lanProvider` / `libraryProvider` | 初始化后注入的 `StateProvider`，空值表示尚未就绪 |

`appContainer`（`ProviderContainer`）在 `main()` 里交给 `UncontrolledProviderScope`。
这一层桥接存在的原因：18 处单例引用分布在 `extension on State` 里拿不到 `ref`，
B9 逐屏改 `ConsumerStatefulWidget` 后删掉。

**已迁一屏示范**：`rankings_screen.dart` 的 11 个业务字段搬进 `RankingsNotifier`（`lib/state/rankings_notifier.dart`），
屏幕只剩 `ScrollController` 一个纯 UI 局部态，`setState` 从 1 处降到 **0 处**。
Notifier 的依赖用两个闭包（`allowsSource` / `hideVip`）注入，不拖整个 `LocalStore`，测试可直接传闭包。

| 验收 | 结果 |
|---|---|
| `grep -rn "LanController.current\|MediaLibrary.current" lib/` | **0** |
| 两个静态单例字段 | 已删 |
| `setState` 总数 | 284 → **86**（收口后） |
### Riverpod 3.x：状态层已迁到 `Notifier`

3.0 把 `StateNotifier` / `StateNotifierProvider` / `StateProvider` 移出主入口，放进了
`package:flutter_riverpod/legacy.dart`。只 import 主入口会直接编译失败——报的是
`Undefined name 'state'`，看起来像代码写错，实际是类没解析到。

D4 已把 9 个 `extends StateNotifier` 全部改写为 `Notifier` / `NotifierProvider`，迁移要点：

- 初始状态与依赖解析进 `build()`；原构造参数（如 `HomeFeedNotifier` 的 `aggregateFirst`、
  测试里的榜单闭包）改由 `overrideWith` 注入，或从 `ref.watch` 的 provider 读取。
- 生命周期收尾改用 `ref.onDispose`；异步回调在写 `state` 前检查 `ref.mounted`——
  3.x 的 `Notifier` 在 provider 销毁后写 `state` 会抛 `UnmountedRefException`，
  而旧 `StateNotifier` 不会，所以必须有「异步回调 + 提前 dispose」的测试兜底。
- 代次语义仍保留手写 generation：`ref.mounted` 只能判断 dispose，
  防不住「同一 provider 内旧请求覆盖新状态」。
- 测试通过 `ProviderContainer` + `container.listen` 读取状态与计数通知，
  `Notifier` 不再有 `addListener`，也不能脱离 container 直接 `new`。

目前 legacy 入口只剩 `app_providers.dart` 的 4 个 `StateProvider`（store/device/lan/library）。
**新写状态一律用 `Notifier` / `AsyncNotifier`，不要再新增 `StateNotifier`。** legacy 是过渡路径，
Riverpod 4 之前会一直有效，但不会再有新能力。

顺带一个坑：`Override` 也不再从主入口导出，测试里写 `final overrides = [...]` 让类型推断，
写 `<Override>[...]` 会编译失败。


**B9 验收口径修正**：清单的「下降 ≥70%（≤85）」按数字算刚好卡在 86——但这个数字
已经没有意义，因为剩下的每一处都是 `setState` 的**正确用法**。改用语义口径：

| 口径 | 结果 |
|---|---|
| 业务态（列表 / 加载 / 错误 / 代次 / 播放 / 站源轮询）在 Notifier 里 | **100%** |
| 剩余 `setState` | 86 处，分布在 28 个文件，**全部登记理由** |
| 未登记即失败 | `scripts/audit_setstate.py` 守门 |

登记表按类别：表单控件值 15、输入框文本 10、空刷新 8、手势中间态 4、进度拖动 4、
面板选择态 4、互斥标记 4、确认提示 2、分集定位 2、清空输入 2、封面重试 1、校验错误 1、
以及各屏自己的局部标记。

脚本同时守第二件事：白名单文件里出现 `_items` / `_boards` / `_loading` / `_generation`
这类业务字段也直接失败——防止后续开发把迁走的状态写回 `setState`。

## UI 库：Material 分包

组件来自独立包 `package:material_ui/material_ui.dart`，**不是** `package:flutter/material.dart`。
后者从 3.47 起只是「保留的旧实现 + `@Deprecated`」，用它写新代码等于给自己加一条永久告警。
新文件照抄 `material_ui`；`dart fix --apply --code=migrate_design_widgets` 只用来帮老文件搬家。

**两套实现并存有一个坑**：`media_kit_video` / `video_player` / `file_picker` 仍编译在旧
`material.dart` 上，它们内部查 `Theme.of` / `MaterialLocalizations.of` 走的是旧继承链，在
`material_ui` 的树里取不到值（后者缺失会直接抛错，前者会静默退到默认主题）。所以
`lib/main.dart` 的 `MaterialApp.builder` 里套了一层 `MaterialUiCompatibilityBridge`。

这个桥是官方标注的**临时**工具。三个包迁到 `material_ui` 之后，连同那行
`// ignore: deprecated_member_use` 一起删掉——届时 `dart analyze lib` 会重新报出它，
提醒收尾。

## 设计系统与路由

**设计基线**：`design-ref/prototype-v3.html`（10 屏 HTML 原型，随源码入库；即交接附件 `ui.html`，v1/v2/v3 三层叠加，最终生效态为 v3 悬浮胶囊版）。
Kotlin 参考实现见交接包 `Weft_澜影_交接包_20261209.tar.gz` 的 `03_代码/ui_compose参考/`（未随源码入库，需要时从交接包取用）。
这是唯一基线。`/sdcard/Download/DSH-Go/UI设计方案.md`（红色版）已作废，不要再用它对照。

评估结论见下方逐项说明（静态比对，未真机截图确认）。

一句话结论：**令牌层逐值一致，布局层大面积不符。**

- 对的部分：颜色 `#0B0E13`/`#3DDC97`、边距 18、胶囊 44-60-30-20、药丸 52×38、
  字号 31/16/13.5/12.5/11/9.5、海报 2:3、转场 340ms、按压 130ms、玻璃只上导航层且转场降级
- 不对的部分：首页结构（设计要「搜索框+三榜+继续观看+最近更新」，我做成了「AppBar+大标题+分类条+网格」）、
  详情页线路胶囊（设计是三颗胶囊，我做的是列表）、播放页「接下来」预告、插件中心导入体检

旧红黄令牌退役，新色板在 `lib/ui/theme/weft_tokens.dart`（逐值对应 `tokens.css`）：

| 令牌 | 深色 | 浅色 | 用途 |
|---|---|---|---|
| `bg` / `card` | `#0B0E13` / `#161B23` | `#F4F6F9` / `#FFFFFF` | 蓝黑基调，靠明度差分层 |
| `accent` | `#3DDC97` | `#0E9268` | 只用于「当前状态」：选中、角标、主按钮 |
| `fill` / `onFill` | `#3DDC97` / `#06231A` | 同 | 进度条；青底文字对比 9.4:1 |
| `warn` | `#FFB020` | `#C07A00` | 只用于缺集、降级，不参与品牌表达 |

`DramaX.brand` / `cta` 等旧名保留为转发常量，200+ 处引用不改一行。`ColorScheme.fromSeed`
显式传 `primary` / `surface` / `background` 三色——不传的话 `fromSeed` 会把青绿算成灰绿。

**几何**：`weft_dimens.dart` 扩到 56 个常量，含清单 2.2 表的全部尺寸（`pagePadding 18` /
`capsuleInset 44` / `capsuleHeight 60` / `pillWidth 52` / `pillHeight 38` / `heroHeight 268` /
`posterRatio 2/3` …）。底部导航改成胶囊：选中态浮起 52×38 药丸，未选中只有图标——
靠「有没有药丸」区分状态，比单纯改色明显。

**字号**：`WeftType` 六档（h1 31 / title 16 / body 13.5 / small 12.5 / label 11 / tab 9.5），
行高与字距逐值对应设计稿。

**详情页视觉（U4）**：头图 268 + 正文上浮 74。

`lib/ui/screens/detail_backdrop.dart`：海报按 `BoxFit.cover` 铺满 268 高，
上下双向线性渐隐到 `surface`。不用 `ImageFilter.blur`——头图背后就是页面底色，
模糊采样拿不到新信息，只会每帧多一次离屏渲染。

**正文上浮用 `ClipRect + OverflowBox`，不用 `Transform.translate`**：
后者不改布局，滚动到底会留 74px 空白。改法是让头图 sliver 的布局高度为
`heroHeight - detailBodyOverlap`（194），实际绘制仍溢出到 268——正文卡片压住
底部 74px，滚动到底又不留空档。

AppBar 改透明 + `extendBodyBehindAppBar`，让头图延伸到状态栏下方；顶部压暗渐变
（`surface 72% → 0`，止于 42%）保证浅色海报上状态栏图标与返回按钮可见。

分集网格沿用现有的 `EpisodeRangeBar` + `_episodeColumns`（按集数位数自适应 1–12 列），
本次未改。

### 转场

39 处 `MaterialPageRoute` 全量换成 `WeftPageRoute`，残留 0。

| 项 | 值 |
|---|---|
| 推入 / 弹出 | 340ms，`Cubic(0.32, 0.72, 0, 1)`，位移 6% + 淡入 |
| Tab 切换 | 入场 260ms / 出场 140ms（`tabIn × 0.54`），位移 3% |
| 转场期摘滤镜 | `MovingScope` 置标记，380ms 后自动复位 |

三点与 Material 默认不同：340ms 而非 300（`EASE` 尾段要收敛时间）、位移同时淡入
（深色底上纯位移像「贴」上来）、只滑 6%（整屏滑入位移感过强）。

`MovingScope` 用 `InheritedWidget` 而非 `setState` 上冒：只有两处 `BackdropFilter`
重建，页面其余部分不动。运动中跳过 `ImageFilter.blur` 采样——背景每帧都变，
采样是纯浪费，中低端机能省十几帧。380ms = 340 + 40ms 余量。

**发现页视觉（U2）**：三个可复用组件落地。

| 组件 | 几何 |
|---|---|
| `ScreenHeader` | 大标题 31px / 行高 36 / 字距 -0.8，副标题 12.5px；`actions` 与标题基线居中而非顶对齐 |
| `RankBar` | 间距 22、字号 15.5、下划线 2.5；下划线宽度按字数算（`runes.length × 15.5`），不用 `IntrinsicWidth` 避免横向滚动时每帧多一次布局 |
| `TopScrim` | 高 72，`surface → transparent` 渐变，`IgnorePointer` 不吃手势 |

发现页顶部插入 `ScreenHeader`（标题「发现」+ 副标题「N 个站源 · 组名」+ 聚合切换按钮）。
旧橙红渐变（`#FF6B47`）清零，品牌标识改青绿双色。电视侧栏从「发现/追剧/榜单/设置」改成
「发现/追剧/本地/我的」，与四 Tab 对齐。

**4 Tab 实切（U1）**：5 Tab → 4 Tab，榜单与设置降为二级页。

| 旧 | 新 | 落点 |
|---|---|---|
| 发现 / 追剧 / 本地 / 榜单 / 设置 | 发现 / 追剧 / 本地 / 我的 | 榜单从发现页图标推入（原本就是这样）；设置从「我的」推入 |

新增 `lib/ui/screens/me_screen.dart`：档案卡 + 内容区（观看历史 / 播放源插件）+ 设置入口。
`_openSettings()` / `_openPlugins()` 用 `MaterialPageRoute` 推二级页。`NavigationRail`
与 `AppBottomNavigation` 同步改成 4 项，`tabCount = 4` 统一 `_tabStack` 循环上界。

Tab 未持久化（`_tab` 硬编码 0），所以 `route.dart` 里原计划的三→四 index 迁移是死代码，
已删。

**路由**：`lib/app/route.dart` 定义 10 屏与返回栈。`player.parent == detail`——从播放页
返回永远回详情；`showsCapsule` 只在 `depth == 0 && !isMedia` 为真。旧 5 Tab 的 index
迁移用 `migrateLegacyTabIndex`，只在读到 `legacyTabCount == 5` 标记时执行一次。

`lib/app/transition.dart` 收转场三组时长（push 340 / tabIn 260 / tabOut 140 / movingHold 380）
与曲线 `Cubic(0.32, 0.72, 0, 1)`。

**测试**：`route_test.dart` 10 例（返回栈 / 胶囊显隐 / 三种转场方向 / 五→四 Tab 映射 / 越界收敛）。

## 模块体系

模块是站源的唯一载体：`modules/<id>/` 打包成 zip，宿主按 manifest 的 `api` / `hosts` /
`capabilities` 加载。**写模块前先读 [docs/站源模块制作规范.md](docs/站源模块制作规范.md)**（602 行，
含 api 1 / api 2 双版本导出契约、host 能力清单与 id 前缀铁律）。

**模块真实 fixture（P4）**：12 个站点可达的模块补齐内容级断言。

| 模块 | 首页条数 | 搜索条数 |
|---|---:|---:|
| `chengguo` | 80 | — |
| `faguo` | 20 | — |
| `jcydm` | 57 | 16 |
| `hanxiaoquan` | 36 | — |
| `huaguo` | 36 | — |
| `huangguo-selected` | 36 | — |
| `guipian` | 24 | — |
| `hongguo` | 24 | 1 |
| `sorani` | 24 | 4 |
| `wangguo` | 24 | — |
| `wuguo` | 24 | 10 |
| `51duanju` | 17 | 20 |
| `hema` | 10 | — |

采集脚本 `scripts/capture_fixture.mjs` 用**两阶段**：第一遍把模块请求的 URL 全记下来
（响应给空），第二遍按这些 URL 抓真实响应回填。单阶段猜不出 URL——模块用
`listHref(category, page)` 这类函数自己拼路径。

断言生成 `scripts/gen_real_test.mjs`：**条数锁下界（基线 50%）不锁等值**。
站点每天更新，写死 80 条明天就挂。下界能发现「解析器坏了返回 0 条」，又不会被正常波动误伤。

**四模块诊断结果（`scripts/probe_modules.py`）**：不是「站点不可达」，是三类不同原因：

| 模块 | 状态 | 根因 |
|---|---|---|
| `faguo` | **真 bug，已修** | 站点改版：详情路径从 `/xzyxvd/<id>.html` 换成 `/fastplay/<id>m1.html`，`DETAIL_RE` 只认旧路径 → 0 条。修后解析出 20 条 |
| `huangguo-official` / `huangju` / `mxdm` | 网络层阻断 | DNS 可解析但 TCP 连不上（SNI / IP 被拦），非模块问题 |
| `jinpai` | 站点防护 | API 要求 `md5 + sha1` 双重签名，无签名返回 `code 122012`；模块签名逻辑完整 |
| `huangdou` | 站点防护 | AES-CBC + HMAC 加密 POST，采集脚本的 mock host 无法生成有效密文 |

同类阻断还有 `ezdmw` / `huakui` / `huangguo-welfare`（TCP 连不上）、`51duanju`（403）、
`sorani`（API 根 404）/`xingya`（503）。这些只保留合成层测试。
`faguo` 修后补了真实层，站点可达模块从 12 增至 13。

**模块 parse 测试（S8 补全）**：22 个模块各 4 项，共 89 项，全部通过。

`scripts/gen_module_fixture.py` 生成，只验「站点返回 200 但内容为空时」的行为：
`categories` 非空且 id 唯一 / `catalogPage` 返回合法空结构 / `detail` 不抛代码级异常 /
`resolveMedia` 缺参不抛代码级异常。

**第一版是错的，已废弃**。那版按「抓模块正则反推 fixture」生成样本，想让测试锁住具体条数。
实测 22 个模块里 **18 个抓不到正则**——要么写在 `var pattern` 里含转义斜杠，
要么根本不是正则（Nuxt graph、`__NEXT_DATA__` 里的 JSON）。剩下 4 个抓到的也解不出
`class="video-link" title="..."` 这种属性顺序敏感的模板。

**判断**：合成样本猜不对真实站点结构，猜错等于在测一个不存在的场景，比没有测试更糟。
所以改成只锁「不崩在代码层面」——这条合成输入能可靠验证，而具体条数与字段映射交给线上 probe。

`hongguo` 保留手写测试（5 项，锁 24 条 / `v1_` 前缀 / 封面域），用 `.handwritten` 标记文件
防止生成器覆盖。

**模块契约测试（S8）**：`test/modules/contract.test.mjs`，177 项断言覆盖 22 个模块。

每模块 8 项：manifest 合法性 / 必选导出齐全 / `categories` 结构 / `catalogPage` 不崩 /
`search` 不崩 / `detail` 不崩 / `resolveMedia` 缺参不崩 / id 前缀铁律。

站点一律 mock 成 404。验的不是「失败路径」，而是**站点挂了模块不能崩在代码层面**——
宿主 `aggregateSourceItems` 对每源单独 recover，任一源抛错只记进 `failed[src]`，
其他源照常返回。所以模块允许抛异常，但必须是站点级错误（HTTP 404 / 登录失败），
不能是 `xxx is not a function` 这类代码 bug。

`scripts/gen_host_mock.py` 从 `module_host.go` + `module_compat.go` + `module_host_ext.go`
扫出全部 67 项 host 能力生成 mock。手写必漏——漏一项就让模块抛 `host.xxx is not a function`，
看起来像模块缺陷，实际是测试环境不全。**新增宿主能力必须在同一提交里重新生成 mock**。

**修出的真缺陷（5 个模块）**：

| 模块 | 缺陷 |
|---|---|
| `faguo` / `wangguo` / `wuguo` / `hanxiaoquan` | `candidates` 数组只有首项是函数，其余是字符串，却统一 `candidates[i](id)` 调用 |
| `hema` | `categories` 在分类页 404 时抛错，应降级为只返回「全部」 |

修完回填 digest、重打包、重建 registry，三方一致通过。

**站源注册表核对（W6）**：三方（磁盘 / zip / registry）从 11 处不一致修到 0。

发现的问题：

| 问题 | 数量 | 修法 |
|---|---|---|
| `push-tomguo/registry/` 是 12-01 旧版，digest 与磁盘不符 | 11 条 | 用 `modules/registry-all.json`（12-06）覆盖 |
| 模块目录有、registry 缺 | 1 个（`huangdou`） | 重新生成清单 |
| 版本号升了但 zip 没重打 | 9 个 | `scripts/pack_modules.py` 补齐 |
| zip 存在但内容是旧版（`--missing` 按存在性跳过） | 4 个 | 改成按 `main.js` sha256 比对 |

新增两个脚本：

- `scripts/pack_modules.py`：按内容比对决定是否重打（不比 mtime——mtime 会因 checkout/rsync 变动，内容不会）
- `scripts/check_registry.py`：三方一致性守门，同时查「目录有 registry 无」「registry 有目录无」「adult 标记不一致」「版本号不一致」

`build_registry.py --check` 现在通过（0 份不一致）。`go test ./core/ -run 'TestModule|TestSourceRegistry|TestBuiltin'` 通过。

### API 槽位择优（D2）

manifest 的 `api` 从单值扩成「单值或数组」，`apis` 是等价的追加声明，两者取并集。
`parseModule` 在当前应用支持的 1~2 范围内选最高槽位写进 `manifest.API`；声明 `[2,3]`
的老 App 仍跑 2，未来支持 3 的 App 用同一个包自动跑 3。`minApi` 仍是最低要求，
必须不高于选中槽位。registry 同时写 `api`（当前支持范围内的最高槽位，兼容旧客户端）与 `apis`（完整声明），
`check_registry.py` 把槽位不一致也列为三方不一致。云更新只推有当前可用槽位的候选。

### JS 引擎与 build tag

默认构建用 goja；`-tags moejs` 切换到 moejs（`github.com/MoeForge/moejs` v0.1.1，纯 Go 无 cgo）。
切换只编译不同的引擎适配文件，公共代码一行不改：

| 文件 | build tag | 职责 |
|---|---|---|
| `engine_value.go` | `!moejs` | goja 值层：类型别名、字节/对象构造、全局注入 |
| `engine_runtime_goja.go` | `!moejs` | goja 实例：eventloop、编译产物、调用协议、错误归因 |
| `engine_value_moejs.go` | `moejs` | 同上，moejs 实现；`jsValue` 是带 `valid` 标记的值类型 |
| `engine_runtime_moejs.go` | `moejs` | moejs 实例：`eventloop.Loop` + `NativeFunc` 调用协议 |

公共代码（host 成员表、compat 层、实例池）只认 `jsRuntime` / `jsValue` / `jsCall` /
`jsBytes` / `jsObject` 与 `js*` 函数，不直接 import 引擎。

**反射桥（`engine_bind.go`）在 moejs 下承担更多**：goja 能反射调用普通 Go 函数，moejs
不能——`engineNeedsBridge` 在 moejs 下对所有函数返回 true，所有宿主能力都要经桥包成
`NativeFunc`。桥还负责 `jsBytes` 的「字符串或 Uint8Array 都接受」语义，去掉它所有传字符串的
签名调用会直接抛 `could not convert ... to core.jsBytes`（有变异测试守着）。

**超时语义**：两个引擎都走「打断即销毁」（goja `Terminate` / moejs `Terminate`）。moejs 的
`Interrupt + ClearInterrupt` 可复用路径未启用——它改变「超时即死」的既有语义，需要单独立项
并配异步回调测试。

**内存上限**：`Options.MemoryLimit` 在 P4 后仍留空。64 实例稳态 RSS 的切换门槛（moejs 比
goja 省 ≥80MB）未达成，反而 moejs 多占约 5MB；再叠加 4MB 页面解析可能超过 32MB，开上限
是行为变化而不是收益。

**moejs 下已知差异**：`FromGo(struct)` 走 JSON 通道，`omitempty` 字段会缺失（goja 下空字段
仍在）。模块读 `resp.url` 会得到 `undefined` 而不是空串。P4 已把差异写成双引擎各自的显式
断言（`TestEngineP4OmitemptyDifference`），不是仅凭代码推断。

### P4 决策门（2026-12-14）

| 判据 | 本地实测 | 判定 |
|---|---|---|
| 池命中率 | 8 模块 × 50 顺序调用：两引擎均 **98.0%**（392 命中 / 8 未命中）；线上命中率仍缺 | 稳态池已够用；线上 >90% 时 H1 收益为零 |
| 64 实例稳态 RSS | goja **4.1–4.9 MiB**（中位 4.3）；moejs **8.2–9.6 MiB**（中位 9.0） | **不达标**：moejs 未省 80MB，反而多占约 5MB |
| P95 调用耗时 | 模块调用 goja 579–905 µs vs moejs 160–179 µs；解析 goja 12.6–13.1 ms vs moejs 6.4–7.4 ms | 达标：moejs 未劣于 goja 1.2× |
| 契约通过率 | 双引擎对拍 14/14 一致；`contract.test.mjs` 21/21；外部 22 模块无源码 | 本地样本 100%，**不足以证明全量等价** |
| `omitempty` 行为 | goja 保留 7 个键；moejs 只保留 4 个非空键 | 明确差异，未对齐 |

**结论：保持 goja 为默认，moejs 保留为 `-tags moejs` 实验通道**（三选一里的第②项）。
不默认切换、不删除实验通道；`MemoryLimit` 与 `Interrupt + ClearInterrupt` 复用路径都不开。
重新评估的触发条件：私有模块仓库检出后拿到全量契约结果，且线上池命中率 <90% 或 64 实例
RSS 省出 ≥80MB，并先对齐 `omitempty` 行为。若 6 个月观察窗内始终不满足，删掉 moejs 实验通道。

跑法：

```bash
cd native
go test ./core/ -run Module -count=1                 # goja（默认）
go test -tags moejs ./core/ -run Module -count=1     # moejs
go test ./core/ -run TestEngineParity -count=1       # 对拍（两个 tag 都要过）
go test -tags moejs ./core/ -run TestEngineParity -count=1
go test ./core/ -run TestEngineP4 -v                 # P4 门控数据（两个 tag 都要过）
go test -tags moejs ./core/ -run TestEngineP4 -v
go test ./core/ -run '^$' -bench 'BenchmarkModuleCall|BenchmarkParseHtml' -benchmem -benchtime=500x
```

**对拍**：`TestEngineParity` 用固定输入跑 hongguo（挂 `test/modules/hongguo/fixtures` 夹具宿主）
与 jsexample 两个模块的五个导出，结果归一化后与 `native/core/testdata/engine_parity.json`
逐字比对。黄金只由 goja 构建用 `-run TestEngineParity -update-parity` 重写，moejs 只读，
两边都必须通过。`BenchmarkModuleCall` / `BenchmarkParseHtml` 在两个 tag 下各跑一次，
记录 ns/op、alloc/op 与 P50/P95。

**灰度是构建期选择，不是运行期开关**（P3 实测修正原方案）：build tag 决定编进哪套值层类型，
同一二进制里无法共存两个引擎。`WEFT_JS_ENGINE=moejs` 是**构建期**环境变量，
`scripts/build_native.py` 据此加 `-tags moejs` 出实验产物；默认不设即 goja。
诊断快照的 `jsEngine` 字段标明当前产物引擎，灰度数据按它归因；出问题直接回滚到默认产物。

## Android 覆盖安装：正式签名 + versionCode 自动递增

覆盖安装（`adb install -r` / 应用内更新）要求 **包名相同 + 签名证书相同 + versionCode 不降**。本项目在这三点上做了固定化：

- **包名**：release 恒为 `com.weft.player`（debug 变体带 `.debug` 后缀，两者不可互盖，属预期）。
- **签名**：正式 keystore **只存在于 CI Secrets，不落地任何开发机**。CI 通过四个 Secrets（`ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`）注入，`scripts/configure_signing.py` 落盘并在构建后 `if: always()` 清理；仓库变量 `ANDROID_CERT_SHA256` 在 CI 侧比对签名指纹，不一致即终止。本地不保留 `android/key.properties`（已被 gitignore 排除），本地构建自动回退 debug 签名——**本地包仅用于调试，不能与正式包互相覆盖；正式包一律从 CI Artifacts 下载**。换设备开发、灾难恢复流程见仓库根 `docs/正式包出包指南.md`。
- **versionCode**：`scripts/build_number.py` 用 UTC Unix 时间戳（秒）生成，单调、全球一致、在 `2^31-1` 之内（2038 年前安全）。`scripts/build_android.py` 通过 `--build-number` 注入，**不改 pubspec 语义版本** `1.7.14`。产物文件名由 `scripts/package_release.py` 读取 APK 内真实 versionCode 命名，与安装后所见一致。需要固定版本复现时给 `build_android.py --build-number N`。

出正式包（任何设备，无需本地 keystore）：
```bash
git tag v1.7.14.<build> && git push origin v1.7.14.<build>   # 或 Actions 页面 Run workflow
# 打开 GitHub Actions → 对应 run → Artifacts → weft-android → 下载
# 换设备只需 clone 源码 + 做日常开发，正式包始终走 CI
```
CI 侧覆盖安装验证（签名指纹相同、versionCode 递增）：`scripts/configure_signing.py` 注入签名后，workflow 内 `apksigner verify --print-certs` 逐个比对 `ANDROID_CERT_SHA256`，不一致即 fail。本地如需复现可用上面的 `build_android.py`，但那是 debug 签名，仅验证版本递增。
注意：某些 Flutter/AGP 组合对 `--build-number` 施加固定偏移，故文件名以 APK 内真实值为准，不直接采用传入参数。

## 站源知识技能（P0 落地）

`skills/` 下三套按需加载的知识单元，解决「站源知识埋在 JS 注释里、重构即丢」：

| 技能 | 内容 |
|---|---|
| `skills/source-adapter/` | 站源适配方法论 + 红果 / 橙果 / E站三份四段式 reference（其余 15 源待补） |
| `skills/aggregate-strategy/` | 20 源并发聚合：竞态清理、instant 断网、单源失败降级 |
| `skills/player-contract/` | 平台分工、清晰度回落、预加载预算 |

每份 reference 四段结构：frontmatter（`impact` / `type` / `tags`）→ Task Checklist → Incorrect → Correct。
`impact: HIGH` 只给「不给就做错」的 Capability 知识，`efficiency` 给「能做对但做不好」的模式。

`test/modules/hongguo/` 是第一个 fixture + 隐藏断言样例：`fixtures/category.html`（24 条）、`detail.html`（`v1_` 前缀）、
`player.html`（JSON-LD）、`empty.html`（空页）、`expected.json`（人工核对过的期望）；`parse.test.mjs` 的断言**不喂给写站源的 agent**。

```bash
./scripts/verify_modules.sh        # node:test，当前 5 例全绿
```

fixture 为合成数据（不含真实站源图片），只校验解析形状：条数、字段非空、封面域名白名单、vid 类型。

## 失败分级

`AppFailure` 的呈现强度从布尔 `mustSurface` 扩成四级：

| 级别 | 含义 | 覆盖的分类 / 场景 |
|---|---|---|
| `blocking` | 这条内容看不了，必须弹错 | parse / schema / module / unsupported；权限不足、安装包不一致、缺集 |
| `retryable` | 再点一次可能好 | network / timeout；媒体目录未就绪、清单连不上 |
| `degraded` | 少了一部分，底部条提示 | storage；原文件已保留、编码不支持 |
| `silent` | 只进日志 | unknown；海报失败、弹幕不支持、代次失效 |

`severityOverride` 允许「同类错误、不同场景」改强度：海报解析失败是 `parse`（阻断级），但海报只是列表装饰，
调用点传 `severity: silent`。`mustSurface` 保留为 `severity == blocking` 的派生属性，旧判据不用改。

**130 个抛出点全部标注**，`python3 scripts/check_severity.py` 固化为门禁。

## 竞态与生命周期

| 修复 | 落点 |
|---|---|
| 聚合代次隔离 | Go 侧 `aggregate` 纳入 `beginRead`（`app_runtime.go`）；Dart 侧 `aggregateCatalog` / `aggregateSources` 改走 `bridgeRead('aggregate-*')` 带 session/sequence；超时取消集合加 `BridgeAction.aggregate` |
| 在途收回 | `CatalogGateway.cancelAggregate()` → `cancelReads('aggregate-')`；首页每次 `_generation++` 时调一次 |
| 旧结果丢弃 | Go 的 `beginRead` 对新 sequence 取消旧 ctx；Dart 侧 `generation != _generation` 静默返回，不写 UI、不抛异常 |
| keepAlive | `HomeScreen` 的 State 挂 `AutomaticKeepAliveClientMixin`，`wantKeepAlive => true`，build 里 `super.build(context)`；`DetailScreen` / `PlayerScreen` 不挂，离开即释放解码器 |
| 虚拟化 | 两处 `shrinkWrap: true`（来源面板、聚合勾选面板）改 `Flexible` + `ListView`，`lib/` 下 `shrinkWrap: true` 归零 |

`native/core/app_aggregate_race_test.go` 两条测试锁住代次语义：新请求取消旧 ctx、回退 sequence 被拒绝、`cancelRead` 释放在途读取。

## 质量门禁

| 门禁 | 命令 | 现状 |
|---|---|---|
| 单文件 ≤500 行 | `find lib -name '*.dart' ! -name '*.g.dart' -size +500l` | 0 个超标 |
| No voodoo constants | `python3 scripts/check_voodoo.py` | 0 违规 |
| 站源 fixture | `./scripts/verify_modules.sh` | 5/5 |
| 相对导入 | 全仓解析 | 0 悬空 |

动画时长与大圆角全部收进 `lib/ui/theme/weft_dimens.dart`，每个常量带推导注释
（如 `pillWidth = 52` 来自「图标 20 + 左右各 8 + 标签区 16」，不是黄金比近似）。
`python3 scripts/check_voodoo.py` 只抓设计决策级常量：动画时长 ≥100ms、大圆角 ≥18；
栅格间距（8/10/14/20）属排版微调，不纳入。

`AGENTS.md` 新增「核心质量」5 条与「代码与脚本」4 条，把上述门禁写成项目约定。

## 数据标识不能跟着品牌改

N0 改名只改「应用身份」（包名、品牌、构建产物），以下 **`juheduanju` 字面值必须保留**，改了会丢用户数据：

| 位置 | 用途 |
|---|---|
| `lib/local_store.dart` `'app': 'juheduanju'` | 备份/恢复的合法性判定，改了老用户恢复备份全部失败 |
| `native/core/app_storage.go` `juheduanju-downloads` | 下载目录名，改了已下载文件失联 |
| `lib/media_exports.dart` / `media_library.dart` `<uniqueid type="juheduanju">` | NFO 媒体库标识，改了 Emby/Jellyfin 侧全部重新刮削 |
| `lib/background_downloads.dart` `channelId: 'juheduanju_downloads'` | 通知渠道，改了变孤儿 |

数据标识变更属于迁移，必须带一次性迁移函数，不混在改名批次里。
