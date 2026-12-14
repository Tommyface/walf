"""manifest / registry 的 API 槽位解析，和 native/core/module_api_slots.go 对齐。

`api` 旧写法是整数；新写法允许数组，`apis` 字段是等价的追加声明。
两者取并集、去重、升序。当前宿主支持 1~2；高于上限的槽位允许出现在声明里
（为 api3 共存留路），但生成 registry 时必须至少有一个当前可用槽位。
"""

from __future__ import annotations

SUPPORTED_APIS = (1, 2)


def parse_api_slots(manifest: dict, supported: tuple[int, ...] = SUPPORTED_APIS) -> list[int]:
    """返回 manifest 声明的槽位；格式或取值范围非法时抛 ValueError。"""
    raw = manifest.get('api', 1)
    values = raw if isinstance(raw, list) else [raw]
    extra = manifest.get('apis') or []
    if not isinstance(extra, list):
        raise ValueError('apis 必须是整数数组')

    slots: set[int] = set()
    for slot in [*values, *extra]:
        if isinstance(slot, bool) or not isinstance(slot, int):
            raise ValueError('api 槽位必须是整数或整数数组')
        if slot <= 0:
            raise ValueError('api 槽位必须大于 0')
        slots.add(slot)
    if not slots:
        raise ValueError('api 槽位不能为空')
    ordered = sorted(slots)
    if not any(slot in supported for slot in ordered):
        raise ValueError(f'api 槽位 {ordered} 中没有当前宿主支持的版本 {list(supported)}')
    return ordered


def select_api_slot(slots: list[int], supported: tuple[int, ...] = SUPPORTED_APIS) -> int:
    """返回当前宿主支持的最高槽位，用于写兼容旧客户端的 api 单值。"""
    for slot in sorted(slots, reverse=True):
        if slot in supported:
            return slot
    raise ValueError(f'api 槽位 {slots} 中没有当前宿主支持的版本 {list(supported)}')
