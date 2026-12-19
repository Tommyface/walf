package core

import (
	"fmt"
	"regexp"
	"strings"

	"weft/native/source"
)

// 模块导出有两种写法：exports.xxx = fn 与 module.exports = {xxx: fn}。
// 静态扫描同时覆盖两种，避免导入时执行未校验代码。
var directExportPattern = regexp.MustCompile(`(?:^|[^\w.$])(?:module\.)?exports\.([A-Za-z_$][\w$]*)\s*=`)

// exportedActions 扫描源码里导出的动作名。对象字面量用括号配对定位完整块，
// 不能用非贪婪正则——它会在第一个内部对象的 } 处截断。
// 先抹掉字符串与注释再配对：正则字面量里的 `'[,}]'` 这类字符会把括号计数带偏。
func exportedActions(code []byte) map[string]bool {
	text := stripJSStringsAndComments(string(code))
	found := map[string]bool{}
	for _, match := range directExportPattern.FindAllStringSubmatch(text, -1) {
		found[match[1]] = true
	}
	for _, block := range objectExportBlocks(text) {
		for _, key := range objectLiteralKeys(block) {
			found[key] = true
		}
	}
	return found
}

// stripJSStringsAndComments 把 JS 字符串、模板字符串、正则字面量、注释替换成空格。
// 静态扫描只看导出键与括号配对，但字符串/正则里可能出现未配对的 `}`、`[` 字符
// （例：jinpai 的 detail() 里 `new RegExp('…' + id + '[,}]')` 与
// `/\\"vodPic\\":/`）。不先抹掉的话括号计数会走偏，后面的 resolveMedia
// 键再也扫不到，模块被误判「缺少必需导出」。
func stripJSStringsAndComments(text string) string {
	out := []byte(text)
	n := len(text)
	blank := func(from, to int) {
		for k := from; k < to && k < n; k++ {
			if out[k] != '\n' {
				out[k] = ' '
			}
		}
	}
	var prev byte
	word := ""
	i := 0
	for i < n {
		c := text[i]
		switch {
		case c == '\n' || c == '\r' || c == ' ' || c == '\t':
			i++
		case c == '/' && i+1 < n && text[i+1] == '/':
			start := i
			for i < n && text[i] != '\n' {
				i++
			}
			blank(start, i)
		case c == '/' && i+1 < n && text[i+1] == '*':
			start := i
			i += 2
			for i+1 < n && !(text[i] == '*' && text[i+1] == '/') {
				i++
			}
			if i+1 < n {
				i += 2
			}
			blank(start, i)
		case c == '\'' || c == '"' || c == '`':
			quote := c
			start := i
			i++
			for i < n {
				if text[i] == '\\' && i+1 < n {
					i += 2
					continue
				}
				if text[i] == quote {
					i++
					break
				}
				if text[i] == '\n' && quote != '`' {
					break
				}
				i++
			}
			blank(start, i)
			prev = quote
			word = ""
		case c == '/' && regexLiteralStart(prev, word):
			start := i
			i++
			inClass := false
			for i < n {
				ch := text[i]
				if ch == '\\' && i+1 < n {
					i += 2
					continue
				}
				if ch == '[' {
					inClass = true
				} else if ch == ']' {
					inClass = false
				} else if ch == '/' && !inClass {
					i++
					break
				} else if ch == '\n' {
					break
				}
				i++
			}
			for i < n && isIdentPart(text[i]) {
				i++
			}
			blank(start, i)
			prev = '/'
			word = ""
		case isIdentStart(c):
			start := i
			for i < n && isIdentPart(text[i]) {
				i++
			}
			word = text[start:i]
			prev = text[i-1]
		default:
			prev = c
			word = ""
			i++
		}
	}
	return string(out)
}

// regexLiteralStart 用「前一个有效字符/单词」判断 `/` 是正则还是除号。
func regexLiteralStart(prev byte, word string) bool {
	switch prev {
	case 0, '(', ',', '=', ':', '[', '!', '&', '|', '?', '{', '}', ';', '+', '-', '*', '%', '<', '>', '~', '^':
		return true
	}
	switch word {
	case "return", "typeof", "case", "in", "of", "new", "delete", "void", "throw", "else", "do", "instanceof", "yield", "await":
		return true
	}
	return false
}

// objectExportBlocks 找所有 module.exports = { ... } 的完整块，按大括号配对。
func objectExportBlocks(text string) []string {
	marker := "module.exports"
	blocks := []string{}
	for offset := 0; offset < len(text); {
		index := strings.Index(text[offset:], marker)
		if index < 0 {
			break
		}
		start := offset + index + len(marker)
		brace := strings.IndexAny(text[start:], "{")
		if brace < 0 {
			break
		}
		open := start + brace
		depth, end := 0, -1
		for i := open; i < len(text); i++ {
			switch text[i] {
			case '{':
				depth++
			case '}':
				depth--
				if depth == 0 {
					end = i
				}
			}
			if end >= 0 {
				break
			}
		}
		if end < 0 {
			break
		}
		blocks = append(blocks, text[open+1:end])
		offset = end + 1
	}
	return blocks
}

// objectLiteralKeys 取对象顶层键：depth==0 且键后紧跟冒号或左括号时认定。
// 左括号对应方法简写（categories() {...}），黑桃等模块用的是这种写法。
func objectLiteralKeys(block string) []string {
	keys := []string{}
	depth := 0
	i := 0
	for i < len(block) {
		char := block[i]
		switch char {
		case '{', '[':
			depth++
			i++
		case '}', ']':
			depth--
			i++
		case '/':
			if i+1 < len(block) && block[i+1] == '/' {
				for i < len(block) && block[i] != '\n' {
					i++
				}
				continue
			}
			i++
		default:
			if depth != 0 || !isIdentStart(char) {
				i++
				continue
			}
			start := i
			for i < len(block) && isIdentPart(block[i]) {
				i++
			}
			key := block[start:i]
			j := i
			for j < len(block) && (block[j] == ' ' || block[j] == '\t' || block[j] == '\n' || block[j] == '\r') {
				j++
			}
			if j < len(block) && (block[j] == ':' || block[j] == '(') {
				keys = append(keys, key)
			}
		}
	}
	return keys
}

func isIdentStart(char byte) bool {
	return char == '_' || char == '$' || (char >= 'a' && char <= 'z') || (char >= 'A' && char <= 'Z')
}

func isIdentPart(char byte) bool {
	return isIdentStart(char) || (char >= '0' && char <= '9')
}

// checkModuleContract 在编译前校验模块导出的五个动作齐全。
func checkModuleContract(id string, code []byte, capabilities []string) error {
	found := exportedActions(code)
	missing := []string{}
	for _, action := range source.RequiredExports(capabilities) {
		if !found[action] {
			missing = append(missing, action)
		}
	}
	if len(missing) == 0 {
		return nil
	}
	return fmt.Errorf("模块 %s 缺少必需导出：%s", id, strings.Join(missing, "、"))
}
