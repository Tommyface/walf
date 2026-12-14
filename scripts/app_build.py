import os
from dataclasses import dataclass


# 模块云更新的编译期注入变量。两个环境变量任一为空，云更新链路在 Go 侧关闭，
# 本地构建与 fork 默认什么都不配，不会连任何更新服务、不信任任何签名。
CLOUD_UPDATE_URL_ENV = 'WEFT_MODULE_UPDATE_URL'
CLOUD_UPDATE_KEY_ENV = 'WEFT_MODULE_UPDATE_PUBKEY'
CLOUD_UPDATE_URL_SYMBOL = 'weft/native/core.nativeModuleUpdateURL'
CLOUD_UPDATE_KEY_SYMBOL = 'weft/native/core.nativeModuleUpdatePubKey'


@dataclass(frozen=True)
class BuildVariant:
    all_sources: bool = True

    @property
    def name(self):
        return '澜影'

    @property
    def slug(self):
        return 'weft'

    @property
    def arguments(self):
        return []

    @property
    def flutter_arguments(self):
        return []

    @property
    def linker_flags(self):
        flags = ['-s', '-w']
        url = os.environ.get(CLOUD_UPDATE_URL_ENV, '').strip()
        key = os.environ.get(CLOUD_UPDATE_KEY_ENV, '').strip()
        if url:
            flags.append('-X ' + CLOUD_UPDATE_URL_SYMBOL + '=' + url)
        if key:
            flags.append('-X ' + CLOUD_UPDATE_KEY_SYMBOL + '=' + key)
        return ' '.join(flags)

    @classmethod
    def from_dart_defines(cls, encoded):
        return cls()
