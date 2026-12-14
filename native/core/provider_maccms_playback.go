package core

import (
	"context"
	"errors"
	"fmt"
	"strings"
)

func (d *Downloader) resolveMaccmsPlayback(ctx context.Context, task Task) (providerMedia, error) {
	source, _, valid := splitProviderDramaID(task.DramaID)
	profile, found := d.maccmsProfileForDynamic(source)
	if !valid || !found {
		return providerMedia{}, errors.New("站源信息无效，请刷新详情")
	}
	base := strings.TrimRight(d.providerBaseURL(source), "/")
	pageURL := resolveProviderURL(base+"/", strings.TrimSpace(task.Chapter.PageURL))
	if !isProviderHTTPMediaURL(pageURL) {
		return providerMedia{}, errors.New("缺少播放页地址，请刷新详情")
	}
	visited := map[string]bool{}
	referer := base + "/"
	for depth := 0; depth < 3; depth++ {
		if visited[pageURL] {
			return providerMedia{}, errors.New("播放线路出现循环跳转")
		}
		visited[pageURL] = true
		body, err := d.fetchProviderText(ctx, pageURL, referer)
		if err != nil {
			return providerMedia{}, fmt.Errorf("获取%s播放页失败：%w", profile.Name, err)
		}
		if media := maccmsPlayerMedia(body, pageURL); media != "" {
			return providerMedia{URL: media, Referer: pageURL}, nil
		}
		frame := maccmsPlayerFrame(body, pageURL)
		if frame == "" {
			break
		}
		referer, pageURL = pageURL, frame
	}
	return providerMedia{}, fmt.Errorf("%s 未解析到可播放地址，可能线路失效", profile.Name)
}

// ---------------------------------------------------------------- 接入点辅助

func (d *Downloader) fetchMaccmsChapters(ctx context.Context, source, sourceID string) (string, []Chapter, error) {
	drama, chapters, err := d.fetchMaccmsDetail(ctx, source, sourceID)
	if err != nil {
		return "", nil, err
	}
	return drama.DisplayTitle(), chapters, nil
}
