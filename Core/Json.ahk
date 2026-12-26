; ============================================================
; Core/Json.ahk — 轻量 JSON 解析 / 序列化
; 仅依赖 AHK v2 内置对象，无第三方库
; 实现要点：
;   1. _Quote 补齐 0x00-0x1F 控制字符转义（否则生成非法 JSON）
;   2. 增加递归深度上限，避免异常配置导致栈溢出
;   3. 数字解析失败时抛出明确错误，不再静默返回 0
;   4. 数字起始判定改用 InStr 白名单，修复 true / false / null 字面量被误判为数字
;      （AHK v2 对非数字字符串用 >= / <= 比较会抛 "Expected a Number but got a String"）
; ============================================================

class Json {
    static MaxDepth := 64

    static Parse(str) {
        pos := 1
        text := String(str)
        value := Json._ParseValue(&pos, text, 0)
        Json._SkipWhitespace(&pos, text)
        if (pos <= StrLen(text))
            throw Error("JSON 后存在无效内容，位置：" pos)
        return value
    }

    static _ParseValue(&pos, str, depth) {
        if (depth > Json.MaxDepth)
            throw Error("JSON 嵌套层数超过 " Json.MaxDepth)
        Json._SkipWhitespace(&pos, str)
        if (pos > StrLen(str))
            throw Error("JSON 意外结束")
        ch := SubStr(str, pos, 1)
        if (ch = "{")
            return Json._ParseObject(&pos, str, depth)
        if (ch = "[")
            return Json._ParseArray(&pos, str, depth)
        if (ch = '"')
            return Json._ParseString(&pos, str)
        if (ch = "-" || InStr("0123456789", ch))
            return Json._ParseNumber(&pos, str)
        if (SubStr(str, pos, 4) = "true") {
            pos += 4
            return true
        }
        if (SubStr(str, pos, 5) = "false") {
            pos += 5
            return false
        }
        if (SubStr(str, pos, 4) = "null") {
            pos += 4
            return ""
        }
        throw Error("JSON 无效字符：" ch "，位置：" pos)
    }

    static _SkipWhitespace(&pos, str) {
        while (pos <= StrLen(str) && InStr(" `t`n`r", SubStr(str, pos, 1)))
            pos++
    }

    static _ParseString(&pos, str) {
        pos++
        result := ""
        while (pos <= StrLen(str)) {
            ch := SubStr(str, pos, 1)
            if (ch = '"') {
                pos++
                return result
            }
            if (ch = "\") {
                pos++
                if (pos > StrLen(str))
                    throw Error("JSON 转义字符未完成")
                next := SubStr(str, pos, 1)
                switch next {
                    case '"': result .= '"'
                    case "\": result .= "\"
                    case "/": result .= "/"
                    case "b": result .= Chr(8)
                    case "f": result .= Chr(12)
                    case "n": result .= "`n"
                    case "r": result .= "`r"
                    case "t": result .= "`t"
                    case "u":
                        if (pos + 4 > StrLen(str))
                            throw Error("JSON Unicode 转义无效")
                        hex := SubStr(str, pos + 1, 4)
                        if !RegExMatch(hex, "i)^[0-9a-f]{4}$")
                            throw Error("JSON Unicode 转义无效：" hex)
                        result .= Chr(Integer("0x" hex))
                        pos += 4
                    default: result .= next
                }
            } else {
                result .= ch
            }
            pos++
        }
        throw Error("JSON 字符串未闭合")
    }

    static _ParseNumber(&pos, str) {
        start := pos
        if (SubStr(str, pos, 1) = "-")
            pos++
        while (pos <= StrLen(str) && RegExMatch(SubStr(str, pos, 1), "\d"))
            pos++
        if (SubStr(str, pos, 1) = ".") {
            pos++
            while (pos <= StrLen(str) && RegExMatch(SubStr(str, pos, 1), "\d"))
                pos++
        }
        ch := SubStr(str, pos, 1)
        if (ch = "e" || ch = "E") {
            pos++
            ch := SubStr(str, pos, 1)
            if (ch = "+" || ch = "-")
                pos++
            while (pos <= StrLen(str) && RegExMatch(SubStr(str, pos, 1), "\d"))
                pos++
        }
        raw := SubStr(str, start, pos - start)
        if (raw = "" || raw = "-")
            throw Error("JSON 数字格式错误，位置：" start)
        return Number(raw)
    }

    static _ParseArray(&pos, str, depth) {
        pos++
        arr := []
        Json._SkipWhitespace(&pos, str)
        if (SubStr(str, pos, 1) = "]") {
            pos++
            return arr
        }
        loop {
            arr.Push(Json._ParseValue(&pos, str, depth + 1))
            Json._SkipWhitespace(&pos, str)
            ch := SubStr(str, pos, 1)
            if (ch = "]") {
                pos++
                return arr
            }
            if (ch != ",")
                throw Error("JSON 数组缺少逗号")
            pos++
        }
    }

    static _ParseObject(&pos, str, depth) {
        pos++
        obj := Map()
        Json._SkipWhitespace(&pos, str)
        if (SubStr(str, pos, 1) = "}") {
            pos++
            return obj
        }
        loop {
            Json._SkipWhitespace(&pos, str)
            if (SubStr(str, pos, 1) != '"')
                throw Error("JSON 对象键必须是字符串")
            key := Json._ParseString(&pos, str)
            Json._SkipWhitespace(&pos, str)
            if (SubStr(str, pos, 1) != ":")
                throw Error("JSON 缺少冒号")
            pos++
            obj[key] := Json._ParseValue(&pos, str, depth + 1)
            Json._SkipWhitespace(&pos, str)
            ch := SubStr(str, pos, 1)
            if (ch = "}") {
                pos++
                return obj
            }
            if (ch != ",")
                throw Error("JSON 对象缺少逗号")
            pos++
        }
    }

    static Stringify(value, pretty := true, indent := 2) {
        return Json._Serialize(value, 0, pretty, indent)
    }

    static _Serialize(value, level, pretty, indent) {
        valueType := Type(value)

        if (valueType = "Map") {
            result := "{"
            first := true
            for key, item in value {
                if first
                    first := false
                else
                    result .= ","
                if pretty
                    result .= "`n" Json._Repeat(" ", (level + 1) * indent)
                result .= Json._Quote(String(key)) ":"
                if pretty
                    result .= " "
                result .= Json._Serialize(item, level + 1, pretty, indent)
            }
            if !first && pretty
                result .= "`n" Json._Repeat(" ", level * indent)
            return result "}"
        }

        if (valueType = "Array") {
            result := "["
            first := true
            for _, item in value {
                if first
                    first := false
                else
                    result .= ","
                if pretty
                    result .= "`n" Json._Repeat(" ", (level + 1) * indent)
                result .= Json._Serialize(item, level + 1, pretty, indent)
            }
            if !first && pretty
                result .= "`n" Json._Repeat(" ", level * indent)
            return result "]"
        }

        if (valueType = "String")
            return Json._Quote(value)

        if (valueType = "Integer" || valueType = "Float")
            return String(value)

        return "null"
    }

    static _Quote(str) {
        str := StrReplace(str, "\", "\\")
        str := StrReplace(str, '"', '\"')
        str := StrReplace(str, "`r", "\r")
        str := StrReplace(str, "`n", "\n")
        str := StrReplace(str, "`t", "\t")
        ; 其余控制字符必须转义，否则输出不是合法 JSON
        if RegExMatch(str, "[\x01-\x1F]") {
            out := ""
            len := StrLen(str)
            loop len {
                ch := SubStr(str, A_Index, 1)
                if (Ord(ch) < 0x20)
                    out .= Format("\u{:04x}", Ord(ch))
                else
                    out .= ch
            }
            str := out
        }
        return '"' str '"'
    }

    static _Repeat(text, count) {
        if (count <= 0)
            return ""
        result := ""
        loop count
            result .= text
        return result
    }
}
