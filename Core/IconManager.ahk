; ============================================================
; Core/IconManager.ahk — 图标解析与缓存（全程序唯一实现）
;
; V0.27 存在三套重复的图标解析代码（MenuBuild.ParseIcon /
; IconManager / IconEditor），且对 "\\icons\\x.ico" 这类双反斜杠
; 相对路径处理错误，导致图标静默丢失。V0.28 统一到本类。
;
; 支持写法：
;   shell32.dll:5      系统目录 DLL + 索引
;   shell32.dll,5      逗号等价
;   imageres.dll       系统目录 DLL 第 0 个图标
;   icons\a.ico        脚本相对路径
;   \icons\a.ico       同上（自动修正）
;   \\icons\\a.ico     同上（自动修正多余分隔符）
;   D:\App\x.exe:0     绝对路径
;   %SystemRoot%\x.exe %环境变量% 自动展开
; ============================================================

class IconManager {
    static Cache := Map()        ; "path|index" -> HICON
    static GpCache := Map()      ; "path|index" -> GpImage*
    static MaxCache := 256

    ; ---------------- 解析 ----------------
    static Parse(spec) {
        spec := Trim(String(spec))
        if (spec = "")
            return { file: "", index: 0 }

        spec := StrReplace(spec, ",", ":")
        file := spec
        index := 0
        if RegExMatch(spec, "^(.+):(\d+)$", &m) {
            file := m[1]
            index := Integer(m[2])
        }
        return { file: IconManager.NormalizePath(file), index: Max(0, index) }
    }

    static NormalizePath(file) {
        file := Trim(String(file))
        if (file = "")
            return ""
        if (SubStr(file, 1, 1) = '"' && SubStr(file, -1) = '"')
            file := SubStr(file, 2, StrLen(file) - 2)
        file := Trim(file)

        ; 环境变量
        if InStr(file, "%")
            file := ExpandEnvVars(file)

        ; 多余的反斜杠：\\icons\\a.ico 这类写法统一修正为 icons\a.ico
        ; 真正的 UNC 路径（\\server\share\...）必须原样保留，不能折叠
        if (SubStr(file, 1, 2) = "\\") {
            if RegExMatch(file, '^\\\\[^\\]+\\[^\\]+')
                return file
            file := SubStr(file, 3)
        }
        if InStr(file, "\\")
            file := RegExReplace(file, '\\{2,}', '\')

        if (file = "")
            return ""

        ; 系统目录（裸文件名）
        if !InStr(file, "\") && !InStr(file, "/") {
            if FileExist(file)
                return file
            p := A_WinDir "\System32\" file
            if FileExist(p)
                return p
            return file
        }

        ; 脚本相对路径（含 "\icons\x.ico" 这种以单反斜杠开头的写法）
        ; 即使文件暂时不存在也返回脚本目录下的绝对路径，
        ; 这样配置里写 icons\x.ico 不会在列表里显示成奇怪的相对路径。
        if (SubStr(file, 1, 1) = "\")
            return A_ScriptDir file
        if !RegExMatch(file, "i)^[A-Za-z]:\\")
            return A_ScriptDir "\" file
        return file
    }

    static Compose(file, index := 0) {
        file := Trim(String(file))
        if (file = "")
            return ""
        try index := Max(0, Integer(index))
        catch
            index := 0
        return IconManager.NormalizePath(file) ":" index
    }

    ; ---------------- HICON ----------------
    static Get(spec) {
        info := IconManager.Parse(spec)
        if (info.file = "")
            return 0

        key := StrLower(info.file) "|" info.index
        if IconManager.Cache.Has(key)
            return IconManager.Cache[key]

        hIcon := IconManager.Extract(info.file, info.index)
        if hIcon {
            if (IconManager.Cache.Count >= IconManager.MaxCache)
                IconManager.Clear()
            IconManager.Cache[key] := hIcon
        }
        return hIcon
    }

    static Extract(file, index) {
        try {
            isSystem := (InStr(file, A_WinDir) = 1)
            if (!isSystem && !FileExist(file))
                return 0
            hLarge := 0, hSmall := 0
            count := DllCall("Shell32\ExtractIconExW", "WStr", file, "Int", index,
                "Ptr*", &hLarge, "Ptr*", &hSmall, "UInt", 1)
            if (count <= 0)
                return 0
            if (hLarge && hSmall) {
                DllCall("DestroyIcon", "Ptr", hSmall)
                return hLarge
            }
            return hLarge ? hLarge : hSmall
        } catch {
            return 0
        }
    }

    ; ---------------- GDI+ 位图（绘制用，按图标缓存） ----------------
    ; 说明：扇区图标在一次内容重绘里被反复使用，缓存 GpImage 可省掉
    ; 每次 GdipCreateBitmapFromHICON / Dispose 的成对开销。
    static GetGpImage(spec) {
        info := IconManager.Parse(spec)
        if (info.file = "")
            return 0
        key := StrLower(info.file) "|" info.index
        if IconManager.GpCache.Has(key)
            return IconManager.GpCache[key]
        hIcon := IconManager.Get(spec)
        if !hIcon
            return 0
        bmp := 0
        DllCall("gdiplus\GdipCreateBitmapFromHICON", "Ptr", hIcon, "Ptr*", &bmp)
        if bmp
            IconManager.GpCache[key] := bmp
        return bmp
    }

    ; ---------------- 释放 ----------------
    static Clear() {
        for _, hIcon in IconManager.Cache {
            if hIcon
                try DllCall("DestroyIcon", "Ptr", hIcon)
        }
        IconManager.Cache.Clear()
        IconManager.ClearGpCache()
    }

    static ClearGpCache() {
        for _, bmp in IconManager.GpCache {
            if bmp
                try DllCall("gdiplus\GdipDisposeImage", "Ptr", bmp)
        }
        IconManager.GpCache.Clear()
    }
}
