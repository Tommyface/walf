# 澜影（weft）

Flutter + Go 的多端短剧聚合播放器。站源的请求、解析、在线播放、下载与合并全部在设备本地完成，不依赖自建远程服务。

- 包名 `weft` ｜ 应用 ID `com.weft.player` ｜ 版本 `1.7.14+93`（唯一真源是 `pubspec.yaml`）
- Go 内核模块 `weft/native`，经 FFI 与 Dart 侧通信
- 站源以 JS 模块形式分发（`modules/<id>/` 打包为 zip），主程序不内置任何站源

## 平台与状态

| 优先级 | 平台 | 状态 |
|---|---|---|
| 1 | Android 手机 | 在线播放闭环已实现，产物随 CI 发布 |
| 1 | Windows 电脑 | 同上；`flutter build windows` 只能在 x64 宿主上跑 |
| 2 | Android TV | 遥控焦点与电视布局已接，未做真机走查 |
| 3 | iOS | 原生媒体库与后台任务未接 |

首版范围是**可用的在线播放闭环**：浏览、搜索、剧集详情、选集、播放、错误重试。

## 使用

1. 装好主程序（Android APK / Windows zip）。
2. 进「设置 → 播放源插件」安装站源模块 zip。主程序不内置站源，装完才有内容；
   「站源管理」页用来单独更新模块、测连通与播放检测。
3. 模块清单地址由构建方注入，不硬编码在代码里：

   ```bash
   flutter build apk --dart-define=WEFT_REGISTRY_URL=https://<地址>/registry.json
   ```

   不注入时清单地址为空，界面会提示「由构建方注入」。

## 文档导航

| 文档 | 读者 | 内容 |
|---|---|---|
| 本文件 | 用户 / 初次接触 | 是什么、能干什么、怎么开始 |
| [DEVELOPMENT.md](DEVELOPMENT.md) | 开发者 | 目录结构、桥接层与五面契约、状态层、设计系统、失败分级、质量门禁 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 贡献者 | 分支与回退、本地验证、提交前门禁、代码约束、装机走查 |
| [CHANGELOG.md](CHANGELOG.md) | 追溯者 | S1–S7 收敛、UI 修复六批、B/P/U 系列落地的逐批记录 |
| [docs/站源模块制作规范.md](docs/站源模块制作规范.md) | 模块作者 | api 1 / api 2 导出契约、host 能力、id 前缀铁律 |
| [docs/实测口径.md](docs/实测口径.md) | 所有人 | 各脚本与门禁统计数字的口径定义 |

## 当前状态与待办

**站源模块化进度**：内置源名常量已从 19 个降到 **2 个**，其中 `hongguo` 已有对应模块，
只剩 `huangguo-video` 待迁移（4 处引用，3 个文件）。

```bash
python3 scripts/audit_builtin_sources.py            # 当前：2 个常量 / 1 个待迁移
python3 scripts/check_provider_freeze.py            # 内置站源未增长
```

**待办（按序）**

1. 私有模块仓库接入后迁移 `huangguo-video`：按「建模块 → probe → 影子对比 → 切白名单 → 删旧代码」五步，
   每批用 `check_provider_freeze.py --update` 收紧基线。仓库未检出，当前无法做影子对比，删即功能丢失。
2. `registry.json` 与 `modules/` 的差集对齐。`check_registry.py` 现报「缺少私有仓库目录」并明确提示，
   不静默跳过；接入后用 `--modules` / `WEFT_MODULES_DIR` 指过去即可。
3. `flutter analyze` 全量归零（当前 472 项，全部为存量，无 error）。
4. 恢复集中验证：静态检查 → 构建 → 自动化 → 真机走查，一次性执行。

**已确认的环境约束**

- 真机回归未做：构建只在 CI（GitHub Actions）和 x64 宿主上跑过。
- 2 个 Go 测试依赖 libx264，缺该库的环境会失败（`TestNativeHLSDecodesEncryptedSyntheticMedia` 等），非代码缺陷。

## 数据保存在哪

观看记录、追剧收藏、播放进度与偏好全部留在当前设备（drift + SharedPreferences），不随账号同步。
局域网同步是点对点直传，不经服务器。备份导入导出在「设置与备份」里。
