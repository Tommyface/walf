package core

import (
	"context"
	"errors"
	"fmt"
	"golang.org/x/net/html"
	"strconv"
	"strings"
)

func (d *Downloader) fetchMaccmsDetail(ctx context.Context, source, sourceID string) (Drama, []Chapter, error) {
	profile, found := d.maccmsProfileForDynamic(source)
	if !found {
		return Drama{}, nil, errors.New("该站源不支持网页采集")
	}
	sourceID = strings.Trim(strings.TrimSpace(sourceID), "/")
	if !maccmsNumericID.MatchString(sourceID) {
		return Drama{}, nil, fmt.Errorf("%s 剧集 ID 无效", profile.Name)
	}
	base := strings.TrimRight(d.providerBaseURL(source), "/")
	var lastErr error
	for _, address := range maccmsDetailCandidates(profile, base, sourceID) {
		if err := ctx.Err(); err != nil {
			return Drama{}, nil, err
		}
		body, err := d.fetchProviderText(ctx, address, base+"/")
		if err != nil {
			lastErr = err
			continue
		}
		episodes := maccmsEpisodes(body, profile, address)
		if len(episodes) == 0 {
			lastErr = errors.New("页面未解析到分集")
			continue
		}
		drama := maccmsDetailDrama(body, profile, sourceID, address)
		chapters := make([]Chapter, 0, len(episodes))
		for index, episode := range episodes {
			number := episode.Index
			if number <= 0 {
				number = index + 1
			}
			title := strings.TrimSpace(episode.Title)
			if title == "" {
				title = fmt.Sprintf("第%d集", number)
			}
			chapters = append(chapters, Chapter{
				ID:     providerChapterID(source, sourceID, episode.Key),
				Source: source,
				Title:  title,
				// 播放地址要再发一次请求才拿得到（播放页里的 player_aaaa / iframe），
				// 这里只存标记，真正解析放在 resolveMaccmsPlayback 里按需做，
				// 否则拉一次详情要为每集都多打一个请求。
				VideoURL:       maccmsPlayScheme + episode.Key,
				PageURL:        episode.URL,
				Referer:        base + "/",
				CurrentEpisode: rawEpisode(number),
			})
		}
		sortProviderChapters(chapters)
		chapters = uniqueChapters(chapters)
		// 集数以**实际可播的分集**为准，不用详情页上的"更新至 N 集"：
		// 0.8.11 修黄果时踩过的坑就是"外面 42 集、里面 2 集"，这里宁可少也不能虚报。
		count := len(chapters)
		drama.Episodes, drama.TotalEpisode, drama.EpisodeCount = count, count, count
		return drama, chapters, nil
	}
	if lastErr == nil {
		lastErr = errors.New("未找到该剧的详情页")
	}
	return Drama{}, nil, fmt.Errorf("%s 未取到分集：%w", profile.Name, lastErr)
}

func maccmsDetailCandidates(profile maccmsProfile, base, sourceID string) []string {
	candidates := []string{profile.DetailURL(base, sourceID)}
	// 模板改版常换详情路由，补几个苹果CMS 常见形态做兜底。
	for _, path := range []string{
		"/index.php/vod/detail/id/" + sourceID + ".html",
		"/detail/" + sourceID + ".html",
		"/vod/" + sourceID + ".html",
	} {
		candidate := base + path
		duplicated := false
		for _, existing := range candidates {
			if existing == candidate {
				duplicated = true
				break
			}
		}
		if !duplicated {
			candidates = append(candidates, candidate)
		}
	}
	return candidates
}

func maccmsDetailDrama(body string, profile maccmsProfile, sourceID, detailURL string) Drama {
	document := maccmsDocument(body)
	title := maccmsDetailTitle(document, body)
	if title == "" {
		title = profile.Name + " " + sourceID
	}
	description := truncate(maccmsDetailIntro(document, body), 2000)
	cover := maccmsDetailCover(document, detailURL)
	drama := Drama{
		ID:           providerDramaID(profile.Source, sourceID),
		Source:       profile.Source,
		SourceID:     sourceID,
		Title:        title,
		Name:         title,
		Desc:         description,
		Intro:        description,
		Cover:        cover,
		CoverURL:     cover,
		ChannelName:  profile.Name,
		CategoryName: profile.Name,
	}
	// 连载状态只按页面自己写的来，不猜：苹果CMS 模板里"已完结 / 更新至"都是
	// 正文里明确标出来的，猜错会让卡片上的角标和实际集数互相打脸。
	switch {
	case strings.Contains(body, "已完结"), strings.Contains(body, "完结"):
		drama.ReleaseStatus = "finished"
	case strings.Contains(body, "更新至"), strings.Contains(body, "连载"):
		drama.ReleaseStatus = "ongoing"
	}
	return drama
}

func maccmsDetailTitle(document *html.Node, body string) string {
	for _, name := range []string{"h1", "h2", "h3"} {
		node := maccmsFind(document, func(current *html.Node) bool {
			return maccmsTag(current, name) && maccmsText(current) != ""
		})
		if node == nil {
			continue
		}
		// 花果 / 发果的 h1 后面直接粘着评分（`不做替身后被长公主截胡赐婚8.0`），
		// 只在小数点评分这种形态上剥，避免误伤 `第2季` 这类正常结尾。
		if title := maccmsCleanTitle(maccmsTitleScore.ReplaceAllString(maccmsText(node), "")); title != "" {
			return title
		}
	}
	return maccmsCleanTitle(extractPageTitle(body))
}

// maccmsCleanTitle 把 SEO 标题清成片名。
//
// 四个站的 <title> 长这样：
//
//	短剧《不做替身后被长公主截胡赐婚》全集免费高清在线观看_短剧主演(内详)_花生短剧
//	妈咪受辱，大小姐回国掀翻全场_高清完整版在线观看_爽文短剧 - 短剧网
//	《狂热先生》高清免费观看-泰剧-168影院
//	绝世天医-短剧绝世天医全集-绝世天医免费在线观看 - 免费五五短剧视频分享大全
//
// 共同点是片名一定在 `《》` 里，或者在最前面；后面挂的全是 SEO 尾巴。
// 判"要不要切"靠尾巴里有没有 SEO 词，而不是按分隔符数量硬切 ——
// 否则 `总裁的替身新娘-第二季` 这种正常片名会被砍掉后半截。
func maccmsCleanTitle(raw string) string {
	text := strings.TrimSpace(raw)
	if text == "" {
		return ""
	}
	if match := maccmsTitleBracket.FindStringSubmatch(text); len(match) > 1 {
		if title := strings.TrimSpace(match[1]); title != "" {
			return title
		}
	}
	for _, separator := range []string{"_", " - ", "|", "-"} {
		for {
			head, tail, found := strings.Cut(text, separator)
			if !found {
				break
			}
			head = strings.TrimSpace(head)
			if head == "" || !maccmsTitleTailIsSEO(tail) {
				break
			}
			text = head
		}
	}
	for changed := true; changed; {
		changed = false
		for _, suffix := range maccmsTitleSuffixes {
			if strings.HasSuffix(text, suffix) && len([]rune(text)) > len([]rune(suffix)) {
				text = strings.TrimSpace(strings.TrimSuffix(text, suffix))
				changed = true
			}
		}
	}
	text = strings.Trim(text, "-_|·— ")
	if text == "" {
		return strings.TrimSpace(raw)
	}
	return text
}

// maccmsTitleTailIsSEO 判断标题后半截是不是站点拼的 SEO 尾巴。
func maccmsTitleTailIsSEO(tail string) bool {
	tail = strings.TrimSpace(tail)
	if tail == "" {
		return true
	}
	for _, marker := range []string{"短剧", "全集", "在线观看", "免费", "高清", "完整版", "视频", "剧场", "影院", "网", "动漫"} {
		if strings.Contains(tail, marker) {
			return true
		}
	}
	return false
}

func maccmsDetailIntro(document *html.Node, body string) string {
	for _, name := range []string{"DramaDetail_intro", "module-info-introduction-content", "detail-content", "video-info-content", "desc", "introduction"} {
		node := maccmsFind(document, func(current *html.Node) bool { return maccmsHasClass(current, name) })
		if node == nil {
			continue
		}
		if text := maccmsText(node); len(text) >= 12 {
			return text
		}
	}
	if description := maccmsMeta(document, "description", "og:description"); description != "" {
		return description
	}
	return extractDescription(body)
}

func maccmsDetailCover(document *html.Node, detailURL string) string {
	if address := maccmsMeta(document, "og:image", "twitter:image"); address != "" {
		if cover := providerCoverAddress(address, detailURL); cover != "" {
			return cover
		}
	}
	// 没有 og:image 的模板（网果 / 伍果）第一张图往往是站标，按"像不像海报"筛：
	// 先认 URL 里的 /upload/vod/、/cover/ 这类路径，再退到尺寸判断。
	var sized string
	for _, image := range maccmsNodes(document, func(current *html.Node) bool { return maccmsTag(current, "img") }) {
		for _, attribute := range []string{"data-original", "data-src", "src"} {
			raw := maccmsAttr(image, attribute)
			if raw == "" || strings.HasPrefix(strings.ToLower(raw), "data:") {
				continue
			}
			cover := providerCoverAddress(raw, detailURL)
			if cover == "" {
				continue
			}
			lower := strings.ToLower(cover)
			for _, marker := range []string{"/upload/vod/", "/cover/", "/image/cover/", "/pic/"} {
				if strings.Contains(lower, marker) {
					return cover
				}
			}
			if sized == "" {
				width, _ := strconv.Atoi(maccmsAttr(image, "width"))
				height, _ := strconv.Atoi(maccmsAttr(image, "height"))
				if width >= 150 && height >= 200 {
					sized = cover
				}
			}
		}
	}
	return sized
}

// maccmsEpisodes 解析详情页的选集链接。
//
// 苹果CMS 的多线路模板会把同一集在 n1 / n2 / n3 三条线路上各列一遍
// （发果实测 9 集 × 3 条线 = 27 个播放链接），只按链接去重会得到 3 倍分集，
// 所以集号能解析出来时按**集号**去重，保留第一条线路。
//
// 集号来源有两个，优先级不同（0.8.24 修正）：
//
//  1. **播放链接里的 nid**（`/play/<id>-<sid>-<nid>.html`、
//     `/index.php/vod/play/id/<id>/sid/<sid>/nid/<nid>.html`）—— 权威。
//  2. 锚文本 / title 里的「第N集」—— 兜底。
//
// 为什么必须先看链接：网果的详情页在选集区**前面**还有一个「立即播放」按钮，
// 它指向 `/play/<id>-1-1.html`（sid=1 是"全集"线路），锚文本是「立即播放」，
// 里面没有任何集号。按旧逻辑它会落到 `index = len(episodes)+1 = 1`，紧接着
// 真正的「第01集」也解析出 1 —— 两集拿到同一个 Key="1"，`providerChapterID`
// 于是给出同一个章节 ID。客户端按 ID 去重，第 1 集被"全集"顶掉；更糟的是
// 章节 ID 重复会让选集列表错位。改用 nid 之后「立即播放」在自己那套 sid 里
// 是 nid=1，与第 1 集（sid=2, nid=1）仍然同号，所以还要按 sid 分组处理。
