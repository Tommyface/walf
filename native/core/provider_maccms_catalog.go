package core

import (
	"context"
	"errors"
	"fmt"
	"golang.org/x/net/html"
	"regexp"
	"strings"
)

func (d *Downloader) fetchMaccmsCatalogPage(ctx context.Context, source string, page int, query string) ([]Drama, bool, error) {
	profile, found := d.maccmsProfileForDynamic(source)
	if !found {
		return nil, false, errors.New("该站源不支持网页采集")
	}
	if page < 1 {
		page = 1
	}
	base := strings.TrimRight(d.providerBaseURL(source), "/")
	var address string
	if strings.TrimSpace(query) != "" {
		if profile.SearchURL == nil {
			return nil, false, fmt.Errorf("%s 暂不支持在线搜索", profile.Name)
		}
		address = profile.SearchURL(base, strings.TrimSpace(query), page)
	} else {
		address = profile.ListURL(base, page)
	}
	// 空地址表示"这个站没有这一页"（发果不分页、花果搜索不分页），
	// 不是错误：交给上层按 hasMore=false 收手。
	if address == "" {
		return nil, false, nil
	}
	body, err := d.fetchProviderText(ctx, address, base+"/")
	if err != nil {
		return nil, false, err
	}
	items := maccmsCards(body, profile, base)
	return items, len(items) > 0, nil
}

// maccmsDistinctDetailLinks 数子树里有几个**不同的**详情链接。
//
// 这是认卡片的锚点：从详情链接的 <a> 往上爬，只要父节点里仍然只有这一个
// 详情链接，说明父节点还是同一张卡片；一旦爬进列表容器（多个详情链接）就停。
// 比写死 class 名稳，因为苹果CMS 模板会给 class 加每站随机的前缀。
func maccmsDistinctDetailLinks(node *html.Node, profile maccmsProfile) int {
	seen := map[string]bool{}
	for _, anchor := range maccmsNodes(node, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		if id := maccmsDetailID(maccmsAttr(anchor, "href"), profile); id != "" {
			seen[id] = true
			if len(seen) > 1 {
				return len(seen)
			}
		}
	}
	return len(seen)
}

func maccmsCardContainer(anchor *html.Node, profile maccmsProfile) *html.Node {
	card := anchor
	for depth := 0; depth < 6; depth++ {
		parent := card.Parent
		if parent == nil || parent.Type != html.ElementNode {
			break
		}
		if maccmsTag(parent, "body", "html", "head") {
			break
		}
		if maccmsDistinctDetailLinks(parent, profile) > 1 {
			break
		}
		card = parent
	}
	return card
}

func maccmsCardTitle(card, anchor *html.Node, profile maccmsProfile, remark string) string {
	for _, name := range []string{"h1", "h2", "h3", "h4"} {
		node := maccmsFind(card, func(current *html.Node) bool { return maccmsTag(current, name) })
		if node == nil {
			continue
		}
		if text := maccmsText(node); text != "" {
			return text
		}
	}
	if title := maccmsAttr(anchor, "title", "aria-label"); title != "" {
		return title
	}
	// 伍果的 wap 模板把每张卡片的 <img alt> 都写成同一个占位名（实测 24 张卡片
	// 全是"疯狗传"），alt 完全不能当标题用。这种情况下只能取"指向同一部剧、
	// 且不是状态角标"的那条文字链接。
	target := maccmsDetailID(maccmsAttr(anchor, "href"), profile)
	for _, link := range maccmsNodes(card, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		if target == "" || maccmsDetailID(maccmsAttr(link, "href"), profile) != target {
			continue
		}
		text := maccmsAnchorLabel(link)
		if text == "" || text == remark || maccmsLooksLikeRemark(text) {
			continue
		}
		return text
	}
	if image := maccmsFind(card, func(current *html.Node) bool { return maccmsTag(current, "img") }); image != nil {
		if alt := maccmsAttr(image, "alt"); alt != "" && !maccmsLooksLikeRemark(alt) {
			return alt
		}
	}
	if text := maccmsText(anchor); text != "" {
		return text
	}
	longest := ""
	for _, link := range maccmsNodes(card, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		if text := maccmsAnchorLabel(link); len([]rune(text)) > len([]rune(longest)) {
			longest = text
		}
	}
	return longest
}

// maccmsAnchorLabel 取链接的"标签文字"。
//
// 桌面模板的标题链接里套着 `<span>片名</span><span>186人在追</span>`，
// 直接取整段文本会把追剧人数拼进片名；wap 模板则是纯文本。两种形态都要认，
// 所以有子元素时只取第一个有文字的。
func maccmsAnchorLabel(anchor *html.Node) string {
	for child := anchor.FirstChild; child != nil; child = child.NextSibling {
		if child.Type != html.ElementNode {
			continue
		}
		if text := maccmsText(child); text != "" {
			return text
		}
	}
	return maccmsOwnText(anchor)
}

var maccmsRemarkText = regexp.MustCompile(`^(?:已完结|完结|全集|更新[全至到].*|全[0-9]+集|[0-9]+人在追|第[0-9]+集|HD.*)$`)

func maccmsLooksLikeRemark(text string) bool {
	return maccmsRemarkText.MatchString(strings.TrimSpace(text))
}

func maccmsCardCover(card *html.Node, pageURL string) string {
	for _, image := range maccmsNodes(card, func(current *html.Node) bool { return maccmsTag(current, "img") }) {
		for _, attribute := range []string{"data-original", "data-src", "data-lazy-src", "src"} {
			raw := maccmsAttr(image, attribute)
			if raw == "" || strings.HasPrefix(strings.ToLower(raw), "data:") {
				continue
			}
			if address := providerCoverAddress(raw, pageURL); address != "" {
				return address
			}
		}
	}
	// 花果这类模板的缩略图 `<a>` 里**没有 <img>**，封面直接挂在链接的
	// data-original 上（用 CSS 背景图渲染），只看 img 会一张封面都取不到。
	for _, anchor := range maccmsNodes(card, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		for _, attribute := range []string{"data-original", "data-src", "data-background"} {
			raw := maccmsAttr(anchor, attribute)
			if raw == "" || strings.HasPrefix(strings.ToLower(raw), "data:") {
				continue
			}
			if address := providerCoverAddress(raw, pageURL); address != "" {
				return address
			}
		}
	}
	return ""
}

// maccmsCardRemark 取卡片上的"更新状态"角标。
//
// 各站模板的类名不同，但都落在同一批语义后缀上；`pic-text` 在发果那类模板里
// 装的是片名本身，所以文本与标题相同时要跳过，否则会拿标题当状态。
func maccmsCardRemark(card *html.Node, title string) string {
	for _, name := range []string{"pic-text", "meta-post-type2", "module-item-note", "totalChapterNum", "lastChapter", "remarks", "note"} {
		for _, node := range maccmsNodes(card, func(current *html.Node) bool { return maccmsHasClass(current, name) }) {
			text := maccmsText(node)
			if text == "" || text == title {
				continue
			}
			return text
		}
	}
	return ""
}

func maccmsReleaseStatus(remark string) string {
	switch {
	case strings.Contains(remark, "完结"), strings.Contains(remark, "全集"), strings.Contains(remark, "全"):
		return "finished"
	case strings.Contains(remark, "更新"), strings.Contains(remark, "连载"):
		return "ongoing"
	default:
		return ""
	}
}

func maccmsCards(body string, profile maccmsProfile, base string) []Drama {
	document := maccmsDocument(body)
	if document == nil {
		return nil
	}
	var items []Drama
	seen := map[string]bool{}
	for _, anchor := range maccmsNodes(document, func(current *html.Node) bool { return maccmsTag(current, "a") }) {
		sourceID := maccmsDetailID(maccmsAttr(anchor, "href"), profile)
		if sourceID == "" || seen[sourceID] {
			continue
		}
		card := maccmsCardContainer(anchor, profile)
		remark := maccmsCardRemark(card, "")
		title := strings.TrimSpace(maccmsCardTitle(card, anchor, profile, remark))
		if title == "" {
			continue
		}
		// 发果那类模板把片名塞在 `pic-text` 里，先取到的"角标"其实就是标题；
		// 拿到标题后重算一次，把它从角标里排除。
		if remark == title {
			remark = maccmsCardRemark(card, title)
		}
		seen[sourceID] = true
		link := resolveProviderURL(base+"/", maccmsAttr(anchor, "href"))
		item := Drama{
			ID:            providerDramaID(profile.Source, sourceID),
			Source:        profile.Source,
			SourceID:      sourceID,
			Title:         title,
			Name:          title,
			Cover:         maccmsCardCover(card, firstNonEmpty(link, base+"/")),
			ChannelName:   profile.Name,
			CategoryName:  profile.Name,
			Remark:        remark,
			ReleaseStatus: maccmsReleaseStatus(remark),
		}
		item.CoverURL = item.Cover
		// 集数只在角标里能解析出来时才填，而且必须落在**合理区间**内。
		//
		// 上限 999 的理由：短剧单集 60~120 秒，整部剧再长也就几百集；
		// 实测脏数据是 `全110109集`（角标文本跨卡片串了）和 880 / 801 / 1100
		// 这类明显不是集数的数字。这类值一旦写进目录，详情页会显示
		// 「共 110109 集」，比不显示更糟 —— 用户会以为这剧有十几万集。
		if count := episodeIndex(remark, 0); count > 0 && count <= maccmsSaneEpisodeCeiling {
			item.Episodes, item.TotalEpisode, item.EpisodeCount = count, count, count
		}
		items = append(items, item)
	}
	return items
}

// ---------------------------------------------------------------- 详情 / 选集
