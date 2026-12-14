package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

type huangguoPreviewSession struct {
	mu      sync.Mutex
	token   string
	expires time.Time
	pending chan struct{}
}

func mediaRequestHeaders(request *http.Request, referer string) {
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", referer)
	request.Header.Set("Accept", "*/*")
	request.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	request.Header.Set("Sec-Fetch-Mode", "cors")
	request.Header.Set("Sec-Fetch-Dest", "empty")
	if origin, err := url.Parse(referer); err == nil && origin.Host != "" {
		request.Header.Set("Origin", origin.Scheme+"://"+origin.Host)
	}
}

func (d *Downloader) isHuangguoVideoURL(address *url.URL) bool {
	configured, err := url.Parse(d.providerBaseURL(sourceHuangguoVideo))
	return address != nil && (strings.EqualFold(address.Hostname(), "huangguo.video") || err == nil && strings.EqualFold(address.Host, configured.Host))
}

func (d *Downloader) doMediaRequest(request *http.Request) (*http.Response, error) {
	return d.doMediaRequestWithClient(request, d.client)
}

func (d *Downloader) doMediaRequestWithClient(request *http.Request, client *http.Client) (*http.Response, error) {
	mediaRequestHeaders(request, request.Header.Get("Referer"))
	if credentials, _ := request.Context().Value(providerMediaCredentialsKey{}).(*providerMediaCredentials); credentials != nil {
		if err := credentials.apply(request); err != nil {
			return nil, err
		}
		client = credentials.client(client)
	}
	for attempt := 0; attempt < 2; attempt++ {
		response, err := client.Do(request)
		if err != nil {
			return nil, err
		}
		if d.limiter != nil {
			d.limiter.observe(request, response)
		}
		observeSourceResponse(request.Context(), response)
		return response, nil
	}
	return nil, errors.New("播放凭证刷新失败")
}

// mediaPlaylistMaxBytes 是单个 m3u8 播放列表的读取上限。
// 短剧播放列表通常在几百 KB 内，4 MB 已足够宽松；超过即视为异常响应，
// 防止把整站错误页/二进制流当播放列表读进内存。
const mediaPlaylistMaxBytes = 4 << 20

// readMediaPlaylistBody 读取播放列表响应体，并把错误拆成三类：
//   - context.Canceled：切集/退出导致的主动取消，属于正常现象，不应作为「源错误」上报；
//   - 读取失败：真实网络错误，保留底层 err 便于定位；
//   - 过大：响应体超过上限。
//
// 旧实现把三者合并为「播放列表过大或读取失败」，切集取消也被记成播放错误，
// 与日志中「捕获播放流程错误: 获取播放列表失败: 播放列表过大或读取失败」对应。
func readMediaPlaylistBody(ctx context.Context, reader io.Reader) ([]byte, error) {
	// 前置检查：切集/退出时 context 可能已取消，此时即便 reader 本身不感知
	// context（如内存缓冲），也应第一时间返回取消，避免误报为播放错误。
	if err := ctx.Err(); err != nil {
		if errors.Is(err, context.Canceled) {
			return nil, context.Canceled
		}
		return nil, err
	}
	body, err := io.ReadAll(io.LimitReader(reader, mediaPlaylistMaxBytes+1))
	if err != nil {
		if errors.Is(err, context.Canceled) || errors.Is(ctx.Err(), context.Canceled) {
			return nil, context.Canceled
		}
		return nil, fmt.Errorf("播放列表读取失败: %w", err)
	}
	if len(body) > mediaPlaylistMaxBytes {
		return nil, fmt.Errorf("播放列表过大（超过 %d MB）", mediaPlaylistMaxBytes>>20)
	}
	return body, nil
}

func (d *Downloader) fetchMediaPlaylist(ctx context.Context, address, referer string) (string, string, error) {
	if !isProviderHTTPMediaURL(address) {
		return "", "", errors.New("播放列表地址无效")
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return "", "", err
	}
	request.Header.Set("Referer", referer)
	response, err := d.doMediaRequest(request)
	if err != nil {
		return "", "", err
	}
	defer response.Body.Close()
	body, err := readMediaPlaylistBody(ctx, response.Body)
	if err != nil {
		return "", "", err
	}
	if response.StatusCode != http.StatusOK || catalogResponseBlockReason(response, body) != "" {
		return "", "", d.catalogResponseError(request, response, body)
	}
	text := strings.TrimSpace(strings.TrimPrefix(string(body), "\ufeff"))
	if !strings.HasPrefix(text, "#EXTM3U") {
		var envelope apiEnvelope
		if json.Unmarshal(body, &envelope) == nil && strings.Trim(string(envelope.Code), `"`) == "5005" {
			return "", "", &legacyAPIError{code: "5005", message: "播放会话已失效"}
		}
		return "", "", errors.New("站源未返回有效的播放列表，链接可能已失效")
	}
	finalURL := address
	if response.Request != nil && response.Request.URL != nil {
		finalURL = response.Request.URL.String()
	}
	return text, finalURL, nil
}
