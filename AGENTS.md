# 澜影开发约定

## 项目目标

构建 Flutter 多端独立应用。站源请求、解析、在线播放及后续下载、合并均在设备端完成；成品不依赖旧短剧库程序、旧项目路径或远程自建服务。可以迁移已经验证的业务逻辑，并将依赖一并纳入本项目。

## 优先级与交付

1. Android 手机和 Windows 电脑同为第一优先级。
2. Android TV 第二优先级，适配遥控焦点与电视布局。
3. iOS 最后实施，单独处理原生媒体库和后台任务限制。
4. 首版优先完成可用的在线播放闭环：浏览、搜索、剧集详情、选集、播放、错误重试。
5. 其他功能按 README.md 中的待办顺序逐项实现，完成后更新状态。不要为了未到优先级的功能推迟首版。

## 实施与验证

按用户 2026-09-21 的要求，目前完成功能优先，暂停测试与回归，待用户安排后集中执行。源码格式整理及任务收尾同步仍执行；未验证的实现明确标为开发快照，不作为通过验收的版本。

恢复集中验证后，先完整实现当前交付范围，再集中执行静态检查、构建、自动化和设备验证；不要每改一个小功能就测试。集中验证发现问题后，修复并执行相关复验。未验证的平台和行为必须明确标注，不得将生成源码等同于可用成品。

直接在本项目中维护源码。临时目录仅放工具、构建缓存和验证产物，不在临时目录维护另一份正式实现。不要修改旧短剧库和果果剧库。

## 核心质量

1. **单文件 ≤500 行**（生成代码除外）。超了按「屏幕 + 状态 + 动作」拆 part，不要靠删注释凑数。
2. **不留时效信息**：不写「2026-Q1 计划」「当前版本临时方案」。时效信息写进 README 的待办表，代码里只写约束。
3. **术语三选一**：`Drama`（代码）/「短剧」（界面文案）/「剧集」（分集语境）。同一处不要混用三种说法。
4. **示例用真实站源名**：写 `hongguo`、`chengguo`、`ezdmw`，不写 `sourceA`、`example.com`。
5. **引用层级 ≤1**：`SKILL.md` 只引用 `references/*.md`，reference 不再往下引。

## 代码与脚本

1. **No voodoo constants**：动画时长与大圆角必须来自 `lib/ui/theme/weft_dimens.dart`，注释写推导。
   校验：`python3 scripts/check_voodoo.py`（0 违规才算过）。
2. **关键操作有验证步骤**：每个脚本、每个站源改动都配一条可执行的验收命令，写进 README。
3. **质量任务有反馈环**：站源改动必须跑 `./scripts/verify_modules.sh`；fixture 断言对写站源的 agent 隐藏。
   脚本先跑 `test/modules/contract.test.mjs`（每模块 9 项契约），再跑各模块的 parse 断言。
   模块根目录由 `test/modules/modules_root.mjs` 统一解析（`WEFT_MODULES_DIR` → 仓库内 `modules/`
   → 仓库外并列 `../modules/`），**不要在测试或脚本里手写 `../../modules` 路径**。
   本仓库当前只随包 1 个模块（`hongguo`），`test/modules/` 下有 25 个测试目录——
   后者依赖私有模块仓库，缺仓库时这些测试无法运行。
   host mock 由 `scripts/gen_host_mock.py` 从 Go 注册表生成（当前 60 个能力），**不要手写**——手写必漏能力。
   模块测试分两层：
   - **合成层**（`gen_module_fixture.py` → `parse.test.mjs`）：空页面输入，验「不崩」。
   - **真实层**（`capture_fixture.mjs` → `real.test.mjs`）：真实站点响应，验「解析出多少条」。
     采集：`node scripts/capture_fixture.mjs <id>...`；生成断言：`node scripts/gen_real_test.mjs <id>...`。
     条数锁下界（基线 50%）不锁等值——站点每天更新，写死条数明天就挂。
     手写测试放 `.handwritten` 标记，生成器跳过。
4. **不写解释性注释**；常量与协议字段的「为什么」写在常量文件的文档注释里。
5. **失败必标 severity**：每个 `AppFailure` 都要给 `severity`（blocking / retryable / degraded / silent）。
   校验：`python3 scripts/check_severity.py`（137/137 才算过）。
6. **part 拆分三禁**：`extension` 里不能有实例字段、不能有 `@override`、不能有 `covariant`。
   校验：`python3 scripts/check_parts.py`（`dart format` 查不出这三类，只能靠它）。
7. **业务态不进 setState**：列表、加载、错误、代次、播放状态必须走 Notifier；
   表单控件值与手势中间态保留 `setState`。新文件要在 `scripts/audit_setstate.py` 的 `RETAINED` 里登记理由。
   校验：`python3 scripts/audit_setstate.py`（未登记即失败）。
8. **注册表三方一致**：模块目录、zip 包、registry 的 `mainSha256` 必须对齐。
   校验：`python3 scripts/check_registry.py`（任一方不一致即失败）。
   缺模块/registry 目录**默认失败**——没校验过就不能是绿灯；确属私有仓库未检出时
   加 `--allow-missing` 显式跳过（会打印可 grep 的「跳过」字样）。
   补包用 `python3 scripts/pack_modules.py <模块根> --out <dist 目录>`。
9. **import 规范**：`lib/` 根目录只允许 `main.dart`；相对路径不许绕路
   （`lib/data/x.dart` 里写 `../data/y.dart` 应改成 `./y.dart`）；不许断链。
   校验：`python3 scripts/check_imports.py`。
10. **内置源迁移进度**：`builtinSourceSpecs` 已为空，但主程序仍有 6 个源的硬编码分支。
    盘点：`python3 scripts/audit_builtin_sources.py`（列出待迁移源与耦合面）。
    判据不是「provider 文件数为 0」——那些文件大半是共享基础设施，删不掉也不该删。
11. **站点诊断**：模块解析 0 条时先跑 `python3 scripts/probe_modules.py`，
    区分网络阻断 / 站点拒绝 / 签名防护 / 模块 bug，不要直接改模块。

## 任务收尾同步

每次完成开发、修复或文档修改后，在必要检查通过、最终回复之前，必须执行 `python3 scripts/finish_task.py --message "本次实际完成的变更"`。脚本只将干净源码同步到本项目同级的 `../weftapp`，并生成 `澜影-YYYYMMDDHHMM.zip` 纯源码压缩包；不要求目标存在 `.git`，不执行提交、tag、分支、推送或其他 Git 操作。同一分钟内重复执行会追加序号，不覆盖已有压缩包，作为可恢复的版本。有后续修改时重新执行收尾，并用 `python3 scripts/sync_source.py --check` 确认一致；失败先处理原因，不要声称已完成。

`weftapp` 是面向 GitHub 的纯源码镜像，不依赖本地 Git 仓库；其余文件与导出源码保持一致，包含源码、必要资源、构建配置、锁文件、测试和 Actions，排除 SDK、第三方依赖目录、缓存、编译产物、签名文件和个人配置。目标目录若已有 `.git`，同步时原样保留但不读取、不修改、不删除。新增源码根目录或构建输入时同步维护脚本的收录规则。

功能版本递增 `pubspec.yaml` 的版本号和构建号。源码恢复以版本号、源码压缩包和 README 记录为依据；未通过检查的代码不得标为已完成版本。

如果正在 `weftapp` 本身工作，不向自身同步；脚本会跳过此情况。不要为了同步另建临时源码副本。

## 代码与资料

文档固定四份，不再新增：`README.md`（用户向说明与优先级待办）、`DEVELOPMENT.md`（架构与硬约定）、`CONTRIBUTING.md`（提交与验收流程）、`CHANGELOG.md`（逐批历史）。`docs/` 只放站源模块规范与实测口径这类长文档。AGENTS.md 仅记录开发约定。

不新增解释性代码注释；常量与协议字段的推导写在文档注释里。采用清晰命名和模块边界。不要提交密钥、个人配置、下载的视频、SDK 或构建缓存。

不要查看、下载、分析或处理站源图片。页面可正常显示海报地址；开发验证使用合成数据或拦截图片请求。用户直接提供的界面截图可以查看。

遵守先实现后集中验证的节奏；未经用户明确要求，不启动子 AGENT。
