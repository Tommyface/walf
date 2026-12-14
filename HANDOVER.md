# 澜影（weft）开发环境交接说明

> 交接包生成日期：2026-12-14｜源码版本：v1.7.14+93（唯一真源 `pubspec.yaml`）
> 本包 = 纯源码镜像 + 红果模块源码 + 完成度与技术升级综合报告 + 站源模块制作规范 + 本交接说明。
> 目标：在新开发环境解压后，按本文即可接手开发、构建、验证与模块维护。

---

## 一、5 分钟快速上手

```bash
# 1. 解压（假设解压到 weft 目录）
cd weft

# 2. 环境版本（务必对齐，见 CI .github/workflows/build.yml）
#    Flutter 3.47.4 stable / Dart 3.13.x / Go 1.24.1+ / Python 3.10+
flutter --version && go version && python3 --version

# 3. 拉取依赖（锁文件存在，建议加 --enforce-lockfile）
flutter pub get --enforce-lockfile

# 4. 编译 Go 核心（Flutter 运行前必须先编译对应平台核心）
python3 scripts/build_native.py --platform android --abi arm64-v8a   # Android
# python3 scripts/build_native.py --platform windows                # Windows

# 5. 运行（桌面可直接；Android 用真机/模拟器）
flutter run

# 6. 出包
python3 scripts/build_android.py --abi arm64-v8a                     # → dist/android
# python3 scripts/build_android.py --abi arm64-v8a --cn-mirrors      # 国内网络镜像
```

**重要**：`flutter run` 前没编译 Go 核心会链接失败。Go 核心通过 c-shared 产出 `libduanju_core.so`（Android）/`duanju_core.dll`（Windows），FFI 入口只有 3 个符号：`DuanjuRequest(json)→json`、`DuanjuFree`、`DuanjuPollEvents`。

---

## 二、本包内容清单

| 路径 | 内容 |
|---|---|
| `lib/` | Flutter 界面与状态层（245 Dart 文件）：core/domain/data/feature/ui 五层 + `main.dart` |
| `native/` | Go 核心（205 Go 文件）：`core/` 运行时、`bridge/` C ABI、`source/` 抽象、`aggregate/` 聚合、`cache/` LRU |
| `android/` `windows/` `ios/` | 三端平台工程；macOS/Linux 未接 |
| `modules/hongguo/` | 红果站源模块源码（`manifest.json` + `main.js`，api2）——**运行时数据目录模块，不随 APK 打包** |
| `test/` `integration_test/` `test_driver/` | 测试与夹具；模块测试在 `test/modules/` |
| `scripts/` | 构建、门禁、模块工具链（40+ 脚本，见下节） |
| `.github/workflows/build.yml` | CI：checks + android/windows/macos 作业，是当前门禁口径权威来源 |
| `docs/澜影-完成度分析与技术升级综合报告.md` | **本包核心报告**：完成度 8 维评分 + 可靠性/扩展性/性能升级评估 + P0/P1/P2 建议 |
| `docs/站源模块制作规范.md` | 站源模块编写规范（602 行，含 manifest 字段、host 能力、测试要求） |
| `AGENTS.md` | 开发约定：单文件 ≤500 行、无时效信息、术语三选一、10+ 门禁脚本校验规则 |
| `README.md` | 使用说明 + 优先级待办 + 平台状态 |
| `DEVELOPMENT.md` | 架构、桥接层、状态层、设计系统、门禁（原 README 架构段） |
| `CONTRIBUTING.md` | 分支与回退、本地验证、提交前门禁、装机走查 |
| `CHANGELOG.md` | 逐批历史记录（原 README 的 S1–S7 / UI 修复 / B·P·U 落地） |

**刻意不含**：`build/`（1.6G 编译缓存）、`dist/`（114M 历史产物）、`.git/`、历史 APK、密钥/签名文件、SDK。这些都不属于可交接源码。

---

## 三、架构速览（接手必读）

```
UI (Flutter)  ── Riverpod/StateNotifier ──  lib/
      │  FFI: DuanjuRequest(json)/DuanjuFree/DuanjuPollEvents
      ▼
Go 核心 (native/core) ── goja 引擎执行 JS 模块 ── modules/<id>/main.js
      │
      ├── 播放核心：HLS/下载/缓冲/加密（app_playback.go / app_downloads.go）
      ├── 缓存聚合：stale-while-revalidate + LRU + 磁盘预算 + 增量事件
      └── host 能力 67 项：fetch/crypto/parseUrl/动态域名/目录上下文/VM 预算
```

**三条红线**（违反任何一条都破坏项目定位）：
1. **零内置站源**：主程序不含任何站点抓取/解析实现，`nativeCatalog`/`nativeDetail` 只走模块适配器或自定义苹果CMS源。站源永远是外部 JS 模块或用户运行时添加的源。
2. **未验证不标完成**：AGENTS.md 规定，未通过门禁的实现只能算"开发快照"，不能写进 README 当成可用版本。
3. **单文件 ≤500 行**：超了按"屏幕 + 状态 + 动作"拆 part，`check_parts.py` 守三禁（extension 无实例字段 / 无 @override / 无 covariant）。

---

## 四、验证门禁（接手第一件事：跑通基线）

```bash
# Python 脚本自测（最快）
python3 -m unittest discover -s scripts -p 'test_*.py'

# Go（硬门禁，必须全绿）
cd native && go test -race ./... && cd ..

# Dart 生产代码（硬门禁，必须 0 error）
dart analyze lib

# 内置源冻结红线（硬门禁）
python3 scripts/check_provider_freeze.py

# 其他质量脚本
python3 scripts/check_voodoo.py          # 动画常量无魔法数字
python3 scripts/check_severity.py        # 130/130 AppFailure 有 severity
python3 scripts/check_parts.py           # part 拆分三禁
python3 scripts/audit_setstate.py        # 业务态不进 setState
python3 scripts/check_imports.py         # 无断链/绕路/平铺
python3 scripts/check_registry.py        # 模块目录/zip/registry 三方一致

# 模块契约 + 解析
bash scripts/verify_modules.sh           # 契约 177 项 + parse 89 项 + real 层

# 站点诊断（模块解析 0 条时先跑，别直接改模块）
python3 scripts/probe_modules.py
```

**已知门禁债务（必须接班处理，见综合报告 P0）**：
- `flutter test`：CI 注释记录 35 通过 / 35 失败（Riverpod 窄接口不匹配），`continue-on-error: true`
- `dart analyze test integration_test test_driver`：约 91 error（旧包路径 `package:weft/xxx.dart`），宽松
- `dart format`：142 文件未格式化，宽松
- **测试数字口径矛盾**：CI 写 35/35，历史交付文档写 400/23——接手后先统一口径再裁决失败项

---

## 五、模块开发工作流

模块是站源的**唯一**接入方式（零内置源原则）。规范全文见 `docs/站源模块制作规范.md`，速查：

```bash
# 1. 脚手架生成模块骨架
python3 scripts/scaffold_module.py <id>

# 2. 编辑 modules/<id>/{manifest.json, main.js}
#    manifest 必填：id/name/version/runtime:"js"/api:2/hosts/capabilities/adult
#    导出五个函数；sha256 用 fill_module_digest.py 回填

# 3. 生成 host mock（必须从 Go 注册表生成，不要手写）
python3 scripts/gen_host_mock.py

# 4. 合成层测试（空页面验"不崩"）
node scripts/gen_module_fixture.py <id> && node test/modules/<id>/parse.test.mjs

# 5. 真实层测试（真实站点响应，验"解析出多少条"）
node scripts/capture_fixture.mjs <id> && node scripts/gen_real_test.mjs <id>

# 6. 打包 + 三方一致性
python3 scripts/pack_modules.py modules --out ../dist
python3 scripts/check_registry.py
```

**红果模块**：`modules/hongguo/` 是 api2 升级样板，含首页去重、榜单分页、搜索本地过滤、详情解析、360p 直链。注意它是**符号链接解引用后的副本**——在本包里是真实文件，可直接在数据目录 `modules/` 下安装测试。安装后 `mainSha256` 需与 manifest 对齐。

---

## 六、综合报告给出的待办优先级（接手路线）

完整论证见 `docs/澜影-完成度分析与技术升级综合报告.md`，此处只列行动项：

| 优先级 | 事项 | 判据 |
|---|---|---|
| **P0** | 模块分发闭环（四入口 + 示例模块） | 新装 5 分钟内可看剧 |
| **P0** | 测试口径裁决 + 门禁收紧 | CI 全量硬门禁 |
| **P0** | Go 1.24→1.26.x + Dart 3.47.9 安全底线 | 三组 cgo 基准实测 |
| **P0** | 统一韧性层（超时/重试/熔断/降级） | 单源故障不拖垮聚合 |
| **P0** | 清理 19 个源名死常量 | 审计报 0 待迁移 |
| **P1** | JS 引擎 moejs 灰度换代 | 全契约回归通过 |
| **P1** | host 能力对齐 + api 槽位 + 拆超长文件 + 埋点 | 见报告第 6、7 章 |
| **P2** | iOS/TV 补齐、权限隐私、健康巡检、差异化体验 | 见报告第 8、9 章 |

**关键路径**：门禁闭环是所有升级的验收尺——没有全绿基线，任何"更快更稳"都无法证明。

---

## 七、合规边界（务必传递给下一位接手人）

1. 本项目只做**架构、工程与产品**开发；站源由外部模块提供，主程序永不内置站点实现。
2. 交接包中**不含**任何逆向分析报告、站点清单或成人内容站相关资料；那些是独立的研究产物，不属于本工程。
3. 不查看、不下载、不分析站源图片（AGENTS.md 明确）；开发验证用合成数据或拦截图片请求。
4. 不提交密钥、个人配置、下载的视频、SDK、构建缓存。

---

## 八、交接检查清单（接手人第一周）

- [ ] 环境版本对齐（Flutter 3.47.4 / Go 1.24.1+ / Python 3.10+），`flutter pub get --enforce-lockfile` 成功
- [ ] Go 核心编译成功，`flutter run` 起得来
- [ ] 四项硬门禁全绿（go test -race / dart analyze lib / check_provider_freeze / unittest）
- [ ] 红果模块能安装并解析出内容（数据目录 modules/ 下）
- [ ] 读完 `AGENTS.md` + `docs/站源模块制作规范.md` + 综合报告第 1、6、7、9 章
- [ ] 与移交人确认：flutter test 35 失败是"业务回归"还是"测试过期"，统一测试数字口径
- [ ] 确认私有模块仓库 / 云更新签名公钥的归属与获取方式（本包只有引擎代码，无部署密钥）
