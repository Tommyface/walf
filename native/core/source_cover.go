package core

import (
	"context"
	"errors"
	"net/url"
	"strings"
)

// coverAddressFetcher 抓取某源详情页并取回海报地址。
type coverAddressFetcher func(d *Downloader, ctx context.Context, drama nativeDrama, source, id string) (string, error)

// coverAddressTable 取代 nativeCoverAddress 里的按源 switch。
// 表外源表示「该站源暂无封面补齐接口」。
var coverAddressTable = map[string]coverAddressFetcher{
	sourceHuangdou: func(d *Downloader, ctx context.Context, drama nativeDrama, _, id string) (string, error) {
		row, err := d.huangdouDetail(ctx, id)
		if err != nil {
			return "", err
		}
		fresh := nativeNormalize(huangdouDramaFromMap(row))
		if fresh.ID != drama.ID {
			return "", errors.New("黄豆详情与请求剧集不符")
		}
		return fresh.Cover, nil
	},
	sourceYeguo: func(d *Downloader, ctx context.Context, _ nativeDrama, _, id string) (string, error) {
		fresh, _, err := d.fetchYeguoDetail(ctx, id)
		return nativeNormalize(fresh).Cover, err
	},
	sourceDSD: func(d *Downloader, ctx context.Context, _ nativeDrama, _, id string) (string, error) {
		fresh, _, err := d.fetchDSDDetail(ctx, id)
		return nativeNormalize(fresh).Cover, err
	},
	sourceCloudFront: func(d *Downloader, ctx context.Context, drama nativeDrama, _, id string) (string, error) {
		if !rankingSourceID.MatchString(id) {
			return "", errors.New("无效的黄果剧集 ID")
		}
		var raw Drama
		if err := d.fetchAPI(ctx, "/api/app/playlet/detail/"+url.PathEscape(id), nil, &raw); err != nil {
			return "", err
		}
		if raw.ID != "" && raw.ID != id && raw.ID != drama.ID {
			return "", errors.New("黄果详情与请求剧集不符")
		}
		for _, value := range []any{raw.Cover, raw.CoverURL, raw.CoverURLSnake, raw.Image, raw.ImageURL, raw.ImageURLSnake, raw.Img, raw.Pic, raw.Picture, raw.Poster, raw.Thumb, raw.Thumbnail} {
			if address := legacyCoverURL(value); address != "" {
				return address, nil
			}
		}
		return "", errors.New("详情暂未返回海报地址")
	},
	sourceHuangguoAI: func(d *Downloader, ctx context.Context, drama nativeDrama, source, id string) (string, error) {
		if !rankingSourceID.MatchString(id) {
			return "", errors.New("无效的黄果剧集 ID")
		}
		return d.fetchHuangguoSortCover(ctx, drama, source, id, "/detail/"+url.PathEscape(id)+"/")
	},
	sourceHuangguoVideo: func(d *Downloader, ctx context.Context, drama nativeDrama, source, id string) (string, error) {
		parts := strings.Split(id, "/")
		if len(parts) == 1 {
			parts = []string{"series", id}
		}
		if len(parts) != 2 || (parts[0] != "series" && parts[0] != "video") || !rankingSourceID.MatchString(parts[1]) {
			return "", errors.New("无效的黄果剧集 ID")
		}
		return d.fetchHuangguoSortCover(ctx, drama, source, id, "/"+parts[0]+"/"+url.PathEscape(parts[1]))
	},
}

// fetchHuangguoSortCover 抓黄果详情页并解析海报，两个黄果源共用。
func (d *Downloader) fetchHuangguoSortCover(ctx context.Context, drama nativeDrama, source, id, route string) (string, error) {
	pageURL := d.providerBaseURL(source) + route
	body, err := d.fetchProviderText(ctx, pageURL, d.providerBaseURL(source)+"/")
	if err != nil {
		return "", err
	}
	fresh, err := parseHuangguoSortDetail(body, pageURL, Drama{ID: drama.ID, Source: source, SourceID: id})
	return nativeNormalize(fresh).Cover, err
}
