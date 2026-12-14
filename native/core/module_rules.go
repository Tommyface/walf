package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// moduleRulesFile 是模块目录里外置选择器规则的文件名（与 manifest.json /
// main.js 同级）。模块用 host.selectRule(html, ruleName) 按规则名读取。
const moduleRulesFile = "rules.json"

// rulesPath 返回模块目录下 rules.json 的完整路径；目录为空时返回空串。
func rulesPath(moduleDir string) string {
	if strings.TrimSpace(moduleDir) == "" {
		return ""
	}
	return filepath.Join(moduleDir, moduleRulesFile)
}

// moduleSelectRule 从模块目录的 rules.json 按规则名取规则并解析 html。
//
// 这是 O1 选择器外置在模块运行时的入口：选择器写在 rules.json 里，改选择器
// 只改 JSON、不必改 main.js 重新发版。每次读盘（不缓存），保存即热生效，
// 与 dev_rule_server 的热更新预览配合可做到「改完立刻看结果」。
//
// 无 rules.json / 无此规则名 / 规则非法时返回错误，模块可回退到写死选择器。
func moduleSelectRule(moduleDir, htmlText, ruleName string) (any, error) {
	path := rulesPath(moduleDir)
	if path == "" {
		return nil, errors.New("当前模块未提供 rules.json")
	}
	if strings.TrimSpace(ruleName) == "" {
		return nil, errors.New("规则名不能为空")
	}
	file, err := loadSelectRules(path)
	if err != nil {
		return nil, err
	}
	rule, ok := file.Rules[ruleName]
	if !ok {
		return nil, fmt.Errorf("%s 中无此规则: %s", moduleRulesFile, ruleName)
	}
	return moduleSelect(htmlText, rule.Selector, rule.Primitive, rule.Arg)
}

// rules.json 把站源的 CSS 选择器规则从 main.js 外置出来。
//
// 结构示例：
//
//	{
//	  "version": 1,
//	  "source": "example",
//	  "rules": {
//	    "catalogItems": {"selector": ".video-item", "primitive": "texts"},
//	    "detailTitle":  {"selector": "h1.title", "primitive": "text"},
//	    "playURL":      {"selector": "video", "primitive": "attr", "arg": "src"}
//	  }
//	}
//
// 模块的 main.js 只需 host.select(html, rule.selector, rule.primitive, rule.arg)，
// 解析逻辑不再写死在 JS 里。改选择器时只改 JSON，热更新即可生效。
type selectRule struct {
	Selector  string `json:"selector"`
	Primitive string `json:"primitive"`
	Arg       string `json:"arg,omitempty"`
}

type selectRulesFile struct {
	Version int                   `json:"version"`
	Source  string                `json:"source"`
	Rules   map[string]selectRule `json:"rules"`
}

// validateSelectRules 校验规则文件：版本号、规则名、选择器、原语白名单，
// 以及 attr/attrs 必须带 arg。返回第一条错误，便于工具链给出可读提示。
func validateSelectRules(file selectRulesFile) error {
	if file.Version < 1 {
		return errors.New("rules.json 的 version 必须 >= 1")
	}
	if strings.TrimSpace(file.Source) == "" {
		return errors.New("rules.json 缺少 source")
	}
	if len(file.Rules) == 0 {
		return errors.New("rules.json 的 rules 不能为空")
	}
	for name, rule := range file.Rules {
		if strings.TrimSpace(name) == "" {
			return errors.New("规则名不能为空")
		}
		if strings.TrimSpace(rule.Selector) == "" {
			return fmt.Errorf("规则 %q 缺少 selector", name)
		}
		if !validSelectPrimitives[rule.Primitive] {
			return fmt.Errorf("规则 %q 使用了未知原语 %q", name, rule.Primitive)
		}
		if (rule.Primitive == selectAttr || rule.Primitive == selectAttrs) && strings.TrimSpace(rule.Arg) == "" {
			return fmt.Errorf("规则 %q 的 %s 原语需要 arg（属性名）", name, rule.Primitive)
		}
	}
	return nil
}

// loadSelectRules 从磁盘读取并校验 rules.json。
func loadSelectRules(path string) (selectRulesFile, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return selectRulesFile{}, err
	}
	var file selectRulesFile
	if err := json.Unmarshal(data, &file); err != nil {
		return selectRulesFile{}, fmt.Errorf("rules.json 解析失败: %w", err)
	}
	if err := validateSelectRules(file); err != nil {
		return selectRulesFile{}, err
	}
	return file, nil
}
