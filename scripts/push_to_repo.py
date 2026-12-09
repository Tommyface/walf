#!/usr/bin/env python3
"""把一个源码镜像目录逐文件 PUT 到 GitHub 仓库，然后触发 build.yml。

不用 git push：本机网络对 GitHub 的 git 协议不稳定（GnuTLS recv error），
Contents API 走 HTTPS 单文件 PUT，超时可重试、可断点续推。

用法：
  export GH_TOKEN=github_pat_xxx
  python3 scripts/push_to_repo.py --src ../weftapp --repo Tommyface/walf \
      --message "Weft 澜影 1.2.4+36 全量源码" [--dispatch] [--wait]

流程：
1. 读目标仓库现有文件列表（带 sha）
2. 逐个 PUT：新文件直接建，已有文件带 sha 更新
3. 可选：dispatch build.yml，轮询 run，列出产物
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import pathlib
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = 'https://api.github.com'
SKIP_DIRS = {'.git', '.dart_tool', 'build', '.idea', '.vscode'}
SKIP_SUFFIX = {'.apk', '.aab', '.keystore', '.jks', '.p12', '.log', '.tmp'}


def api(method: str, path: str, token: str, body: dict | None = None) -> tuple[int, object]:
    url = API + path
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    request.add_header('Authorization', f'Bearer {token}')
    request.add_header('Accept', 'application/vnd.github+json')
    request.add_header('X-GitHub-Api-Version', '2022-11-28')
    request.add_header('User-Agent', 'weft-push')
    if data:
        request.add_header('Content-Type', 'application/json')
    try:
        with urllib.request.urlopen(request, timeout=45) as response:
            raw = response.read().decode()
            return response.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        raw = error.read().decode(errors='ignore')
        try:
            parsed = json.loads(raw) if raw else {}
        except json.JSONDecodeError:
            parsed = {'raw': raw[:200]}
        return error.code, parsed
    except Exception as error:  # noqa: BLE001 - 网络错误分类打印
        return 0, {'error': str(error)}


def list_files(repo: str, token: str) -> dict[str, str]:
    """返回 {路径: sha}。"""
    result: dict[str, str] = {}
    page = 1
    while True:
        code, data = api('GET', f'/repos/{repo}/git/trees/main?recursive=1', token)
        if code != 200:
            print(f'列目录失败 HTTP {code}: {data}')
            break
        for item in data.get('tree', []):
            if item.get('type') == 'blob':
                result[item['path']] = item['sha']
        break
    return result


def blob_sha(data: bytes) -> str:
    """GitHub tree API 里 blob 的 sha 就是 git object 的 sha1。"""
    header = f'blob {len(data)}\0'.encode()
    return hashlib.sha1(header + data).hexdigest()


def local_files(src: pathlib.Path) -> dict[str, pathlib.Path]:
    result = {}
    for path in src.rglob('*'):
        if not path.is_file():
            continue
        rel = path.relative_to(src)
        if any(part in SKIP_DIRS for part in rel.parts):
            continue
        if path.suffix in SKIP_SUFFIX:
            continue
        result[rel.as_posix()] = path
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--src', required=True)
    parser.add_argument('--repo', default='Tommyface/walf')
    parser.add_argument('--message', default='Weft 澜影 源码')
    parser.add_argument('--dispatch', action='store_true')
    parser.add_argument('--wait', action='store_true')
    options = parser.parse_args()

    token = __import__('os').environ.get('GH_TOKEN', '')
    if not token:
        print('缺少 GH_TOKEN 环境变量。请先 export GH_TOKEN=github_pat_xxx')
        return 2

    source = pathlib.Path(options.src).resolve()
    if not source.is_dir():
        print(f'源码目录不存在：{source}')
        return 2

    existing = list_files(options.repo, token)
    files = local_files(source)
    print(f'远端已有 {len(existing)} 个文件，本地 {len(files)} 个文件')

    changed = {
        rel: path for rel, path in files.items()
        if existing.get(rel) != blob_sha(path.read_bytes())
    }
    print(f'内容变化 {len(changed)} 个文件（其余 {len(files) - len(changed)} 个跳过）')
    ok = failed = 0
    for index, (rel, path) in enumerate(sorted(changed.items()), 1):
        content = base64.b64encode(path.read_bytes()).decode()
        body = {
            'message': options.message,
            'content': content,
            'branch': 'main',
        }
        if rel in existing:
            body['sha'] = existing[rel]
        code, data = api(
            'PUT',
            f'/repos/{options.repo}/contents/{rel}',
            token,
            body,
        )
        if code in (200, 201):
            ok += 1
        else:
            failed += 1
            print(f'  [{index}/{len(files)}] 失败 {rel}: HTTP {code} {str(data)[:120]}')
        if index % 50 == 0:
            print(f'  进度 {index}/{len(changed)}  成功 {ok} 失败 {failed}')

    print(f'\n推送完成：成功 {ok}，失败 {failed}')
    if failed:
        return 1

    if options.dispatch:
        code, data = api(
            'POST',
            f'/repos/{options.repo}/actions/workflows/build.yml/dispatches',
            token,
            {'ref': 'main'},
        )
        if code == 204:
            print('build.yml 已触发（HTTP 204）')
        else:
            print(f'触发失败 HTTP {code}: {data}')
            return 1

    if options.wait:
        time.sleep(8)
        code, data = api('GET', f'/repos/{options.repo}/actions/runs?per_page=1', token)
        if code == 200 and data.get('workflow_runs'):
            run = data['workflow_runs'][0]
            print(f"最近 run #{run['id']} 状态 {run['status']} 结论 {run.get('conclusion')}")
            print(f"日志 API：/repos/{options.repo}/actions/runs/{run['id']}/logs")
    return 0


if __name__ == '__main__':
    sys.exit(main())
