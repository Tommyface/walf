package core

import (
	"context"
	"strings"
)

// maccmsPlayScheme 是苹果CMS 源的占位播放地址协议，播放时换成真实地址。
const maccmsPlayScheme = "maccms-play://"

// mediaPlaybackResolver 按占位地址协议重新解析一次播放地址。
type mediaPlaybackResolver func(d *Downloader, ctx context.Context, task Task) (providerMedia, error)

// mediaScheme 是一条「占位地址协议 → 解析方式」的规则。
//
// 详情页只存占位地址的源，播放时都要再抓一次页面换出新地址。
// 之前这段是 resolveProviderMedia 里的两段 `if strings.HasPrefix(...)`，
// 加一种协议就要动主流程；现在加一行。
type mediaScheme struct {
	prefix string
	// applicable 为空表示该协议对所有源生效；否则先用源判定一次。
	applicable func(d *Downloader, source string) bool
	resolve    mediaPlaybackResolver
}

// mediaSchemeTable 按书写顺序尝试，命中即解析。
var mediaSchemeTable = []mediaScheme{
	{
		prefix: maccmsPlayScheme,
		applicable: func(d *Downloader, source string) bool {
			_, found := d.maccmsProfileForDynamic(source)
			return found
		},
		resolve: func(d *Downloader, ctx context.Context, task Task) (providerMedia, error) {
			return d.resolveMaccmsPlayback(ctx, task)
		},
	},
	{
		prefix: customAESPlayScheme,
		resolve: func(d *Downloader, ctx context.Context, task Task) (providerMedia, error) {
			return d.resolveCustomAESPlayback(ctx, task)
		},
	},
}

// resolvePlaceholderMedia 按协议表解析占位地址，返回是否命中。
func (d *Downloader) resolvePlaceholderMedia(ctx context.Context, task Task, source string, media *providerMedia) (bool, error) {
	for _, scheme := range mediaSchemeTable {
		if !strings.HasPrefix(task.Chapter.VideoURL, scheme.prefix) {
			continue
		}
		if scheme.applicable != nil && !scheme.applicable(d, source) {
			continue
		}
		resolved, err := scheme.resolve(d, ctx, task)
		if err != nil {
			return true, err
		}
		*media = resolved
		return true, nil
	}
	return false, nil
}
