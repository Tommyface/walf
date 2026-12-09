#!/usr/bin/env bash
# 站源 fixture 断言（node:test，断言文件对写站源的 agent 隐藏）
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
failed=0
# 契约测试先跑：结构不对时，各模块自己的 parse 断言再准也没意义。
if [ -f test/modules/contract.test.mjs ]; then
  printf '\n[test/modules/contract.test.mjs]\n'
  node --test test/modules/contract.test.mjs || failed=$((failed + 1))
fi
for t in test/modules/*/real.test.mjs; do
  [ -f "$t" ] || continue
  printf '\n[%s]\n' "$t"
  node --test "$t" || failed=$((failed + 1))
done
for t in test/modules/*/parse.test.mjs; do
  [ -f "$t" ] || continue
  printf '\n[%s]\n' "$t"
  node --test "$t" || failed=$((failed + 1))
done
printf '\n失败套件 %d 个\n' "$failed"
exit "$failed"
