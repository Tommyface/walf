/**
 * 模块根目录解析（单一权威位置）。
 *
 * 历史上模块仓库与主仓库是并列的两个 checkout（`weft/` 与 `modules/` 同级），
 * 所以测试与脚本里散落着 `join(here,'..','..','..','..','modules')` 这类
 * 「仓库上一级」假设；而交接包/单仓库检出把模块放在 `weft/modules/` 内。
 * 两种布局同时存在时，同一份测试会一半通过一半 ENOENT。
 *
 * 解析顺序（先命中先用）：
 *   1. 环境变量 `WEFT_MODULES_DIR` —— 私有模块仓库不在本仓库内时显式指路；
 *   2. 仓库内 `<repo>/modules` —— 单仓库检出 / 交接包；
 *   3. 仓库外 `<repo>/../modules` —— 兼容既有的并列双仓库工作流；
 *   4. 都不存在则回落到仓库内路径，让报错指向最可能的位置。
 *
 * 不做「静默跳过」：解析不出模块时测试应当失败，而不是假装通过。
 */
import { existsSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, '..', '..');

export function resolveModulesRoot() {
  const override = process.env.WEFT_MODULES_DIR;
  if (override) return resolve(override);
  const inRepo = join(repo, 'modules');
  if (existsSync(inRepo)) return inRepo;
  const sibling = join(repo, '..', 'modules');
  if (existsSync(sibling)) return sibling;
  return inRepo;
}

export const modulesRoot = resolveModulesRoot();

/** 模块主文件路径。id 必须是纯模块 id（如 `hongguo`），不得含路径分隔符。 */
export function moduleMainPath(id) {
  return join(modulesRoot, id, 'main.js');
}

/**
 * 仓库自带的示例模块目录。
 *
 * 示例模块不在 modulesRoot 里（它不是站源，是给开发者看的样板），
 * 但它必须同样过契约——否则「示例能跑」这件事没有任何测试在保证。
 */
export const exampleModuleRoot = join(repo, 'native', 'module_example');

/** 列出示例模块 id（每个子目录含 main.js 才算）。 */
export function exampleModuleIds() {
  if (!existsSync(exampleModuleRoot)) return [];
  return readdirSync(exampleModuleRoot, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name)
    .filter((id) => existsSync(join(exampleModuleRoot, id, 'main.js')))
    .sort();
}
