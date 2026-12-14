# 贡献指南

> 提交前必读。架构背景见 [DEVELOPMENT](DEVELOPMENT.md)，历史见 [CHANGELOG](CHANGELOG.md)。

## 分支与回退

仓库只维护 `main` 一个远端分支；本机不执行 commit / tag / push（约定见 AGENTS.md）。
批次隔离靠**版本号 + 源码包**，不靠 Git 分支：

| 层 | 标识 | 用途 |
|---|---|---|
| 发布点 | `pubspec.yaml` 的 `version` | 每个功能批次 +1，README 记录当前值 |
| 回退点 | `澜影-YYYYMMDDHHMM.zip` | `finish_task.py` 每次收尾出一份，同分钟追加序号不覆盖 |
| 镜像 | `../weftapp` | 纯源码，随时 `sync_source.py --check` 对齐 |

Gate M1–M5 对应「批次完成的验收门槛」：M1 骨架、M2 数据、M3 播控、M4 UI、M5 发布。
批次做坏了就按版本号取上一份 zip 覆盖回 `weftapp`，再 `finish_task.py` 出新包——
不需要 revert，也不污染远端。

## 本地验证

本机（Android aarch64 proot）有 Dart 与 Go，**没有 Flutter**（官方无 Linux arm64 产物）。

```bash
# Go 侧
cd native && go build ./... && go vet ./core/
go test ./core/ -run 'TestShadow|TestIPC|TestSourceRegistry|TestBuiltin|TestModule|TestCatalog|TestMerge|TestNormalize|TestJaro|TestAppStorage'

# 桥接层、五面契约、本地库（纯 Dart，不需要 Flutter）
dart test test/bridge_contract_test.dart test/gateway_test.dart \
  test/library_test.dart test/store_bridge_test.dart

# 收尾（每次改动后必跑）
python3 scripts/finish_task.py --message "本次实际完成的变更"
python3 scripts/sync_source.py --check
```

宿主有 Flutter 时补跑 `flutter analyze` 与 `flutter test`。全量 `go test ./core/` 含真实网络测试会挂住，用上面的目标测试集。

## 提交前门禁

| 门禁 | 命令 | 判据 |
|---|---|---|
| 单文件 ≤500 行 | `python3 scripts/check_parts.py --strict` | exit=0 |
| 拆分合法性 | 同上：part 内无实例字段 / `@override` / `covariant` | 通过 |
| 站源冻结 | `python3 scripts/check_provider_freeze.py` | 通过 |
| 失败分级 | `python3 scripts/check_severity.py` | 全部标注 |
| 导入健康 | `python3 scripts/check_imports.py` | 断链 / 绕路 / 平铺均为 0 |
| 设计常量 | `python3 scripts/check_voodoo.py` | 0 违规 |
| 模块三方一致 | `python3 scripts/check_registry.py` | 0 份不一致 |

## 代码约束

- **`extension` 里不能放实例字段、不能标 `@override`、不能带 `covariant`**。`part` 只装普通方法；
  字段与 `initState` / `dispose` / `build` 等生命周期方法必须留在宿主类，`check_parts.py` 守这条。
- **每个 `AppFailure` 必须标 `severity`**（`blocking` / `retryable` / `degraded` / `silent`）。
  海报这类装饰性失败在调用点传 `severity: silent`，不要新增未分级抛出点。
- **数据标识 `juheduanju` 字面值不准改**，理由见 [DEVELOPMENT · 数据标识](DEVELOPMENT.md#数据标识不能跟着品牌改)。
- 改桥接协议只动 `lib/data/bridge_actions.dart`；`test/bridge_contract_test.dart` 逐动作锁键集合。
- 相对导入不要绕路（同目录还写 `../data/`），`check_imports.py` 会抓。

## 装机走查

> 说明：旧交接材料引用的 `VERIFY.md` / `/sdcard/Download/DSH-Go/澜影-装机验证清单.md` 未随本次源码交接提供；
> 且那份清单对应的构建（`com.tomguo.ti`「聚合短剧」、5 Tab）与当前源码（`com.weft.player`「澜影」、4 Tab）
> 不是同一版本，其失败项不能直接套用。下方口径作为重新走查的依据保留，验证结果需在当前构建上实测后另行记录。

验证按「装前 → 站源 → 发现 → 搜索 → 详情 → 播放 → 追剧本地 → 我的 → 稳定性」九段走，
共 34 项。每项只记三样：界面原文、状态、判定（通过 / 失败 / 未验证）。
失败项重试两次即停，记原文后跳过。

判定口径区分**应用侧**与**站点侧**：界面文案是应用自己的话（「站源未返回播放地址」）
且其它源同样现象 → 应用侧；有 HTTP 状态码或只有单个源失败 → 站点侧。
判定不了写「未验证」，不猜。

重点看三项本轮改动：
- **4.3** 详情页滚到底不留 74px 空白（`ClipRect + OverflowBox` 是否真生效）
- **2.3** 顶部渐隐（`TopScrim` 72px）
- **0.3** 底部胶囊选中态药丸（52×38）

## 约定

- 文档四分：README（用户）/ DEVELOPMENT（架构）/ CONTRIBUTING（流程）/ CHANGELOG（历史），不另建零散 docs。
- 不新增解释性代码注释。
- 功能版本递增 `pubspec.yaml` 的版本号与构建号。
- 不查看、下载、分析站源图片；只处理海报地址。
- 收尾脚本只同步到 `../weftapp` 并出源码包，不执行 commit / tag / push。
