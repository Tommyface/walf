package core

import (
	"encoding/json"
	"errors"
	"strings"

	"github.com/PuerkitoBio/goquery"
)

// selectActionRequest 是 F3 工具链经 DuanjuRequest 传入的解析请求。
type selectActionRequest struct {
	HTML      string `json:"html"`
	Selector  string `json:"selector"`
	Primitive string `json:"primitive"`
	Arg       string `json:"arg"`
	// RulesPath 非空时从该 rules.json 按 name 取规则，覆盖上面四字段。
	RulesPath string `json:"rulesPath"`
	RuleName  string `json:"ruleName"`
}

// handleSelectAction 实现 native action "select"，供 parse_cli.dart 直连 SO
// 与 dev_rule_server 的预览共用同一份解析逻辑（Go 单测可直接覆盖）。
func handleSelectAction(raw json.RawMessage) (any, error) {
	var req selectActionRequest
	if len(raw) == 0 || json.Unmarshal(raw, &req) != nil {
		return nil, errors.New("select 请求格式无效")
	}
	if req.RulesPath != "" {
		file, err := loadSelectRules(req.RulesPath)
		if err != nil {
			return nil, err
		}
		rule, ok := file.Rules[req.RuleName]
		if !ok {
			return nil, errors.New("rules.json 中无此规则: " + req.RuleName)
		}
		req.Selector, req.Primitive, req.Arg = rule.Selector, rule.Primitive, rule.Arg
	}
	value, err := moduleSelect(req.HTML, req.Selector, req.Primitive, req.Arg)
	if err != nil {
		return nil, err
	}
	return map[string]any{"value": value}, nil
}

// F2 声明式选择器：站源模块用一行 host.select(html, selector, primitive, arg)
// 取代几十行手写 DOM 遍历，main.js 得以瘦到 ≤2KB。选择器规则可外置到
// rules.json，改选择器不必重新发版 JS。
//
// 七个原语（primitive）与返回值类型：
//   - text   第一个匹配的文本        → string
//   - html   第一个匹配的内部 HTML   → string
//   - attr   第一个匹配的属性        → string（arg = 属性名）
//   - texts  所有匹配的文本数组      → []string
//   - attrs  所有匹配的某属性数组    → []string（arg = 属性名）
//   - count  匹配数量               → int
//   - exists 是否存在匹配           → bool
const (
	selectText   = "text"
	selectHTML   = "html"
	selectAttr   = "attr"
	selectTexts  = "texts"
	selectAttrs  = "attrs"
	selectCount  = "count"
	selectExists = "exists"
)

// validSelectPrimitives 是 rules.json 校验与宿主入参校验共用的白名单。
var validSelectPrimitives = map[string]bool{
	selectText: true, selectHTML: true, selectAttr: true, selectTexts: true,
	selectAttrs: true, selectCount: true, selectExists: true,
}

// moduleSelect 对 html 应用 selector + primitive。返回错误而非 panic，
// 便于宿主转成 JS throw、也便于 Go 单测覆盖非法输入。
func moduleSelect(htmlText, selector, primitive, arg string) (any, error) {
	if !validSelectPrimitives[primitive] {
		return nil, errors.New("未知选择器原语: " + primitive)
	}
	if strings.TrimSpace(selector) == "" {
		return nil, errors.New("选择器不能为空")
	}
	if len(htmlText) > moduleHTMLBytes {
		return nil, errors.New("网页内容过大")
	}
	document, err := goquery.NewDocumentFromReader(strings.NewReader(htmlText))
	if err != nil {
		return nil, errors.New("网页无法解析")
	}
	selection := document.Find(selector)
	switch primitive {
	case selectCount:
		return selection.Length(), nil
	case selectExists:
		return selection.Length() > 0, nil
	case selectText:
		if selection.Length() == 0 {
			return "", nil
		}
		return strings.TrimSpace(selection.First().Text()), nil
	case selectHTML:
		if selection.Length() == 0 {
			return "", nil
		}
		return selection.First().Html()
	case selectAttr:
		if arg == "" {
			return nil, errors.New("attr 原语需要属性名参数")
		}
		if selection.Length() == 0 {
			return "", nil
		}
		value, exists := selection.First().Attr(arg)
		if !exists {
			return "", nil
		}
		return value, nil
	case selectTexts:
		list := make([]string, 0, selection.Length())
		selection.Each(func(_ int, node *goquery.Selection) {
			list = append(list, strings.TrimSpace(node.Text()))
		})
		return list, nil
	case selectAttrs:
		if arg == "" {
			return nil, errors.New("attrs 原语需要属性名参数")
		}
		list := make([]string, 0, selection.Length())
		selection.Each(func(_ int, node *goquery.Selection) {
			if value, exists := node.Attr(arg); exists {
				list = append(list, value)
			}
		})
		return list, nil
	}
	return nil, errors.New("未知选择器原语: " + primitive)
}
