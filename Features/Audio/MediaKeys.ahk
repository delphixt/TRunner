; ============================================================
; Features/Audio/MediaKeys.ahk — 音量与媒体键
;
; V0.27 把这些函数混在 Features/WinMgrMedia/WinMgrMedia.ahk 里，
; V0.28 重构时按领域拆分，本文件是当时的遗漏项，现已补齐，
; 保证老配置里绑定"音量增加/媒体播放"等函数的扇区升级后仍然有效。
; ============================================================

VolumeUp(*) {
    Send("{Volume_Up}")
}

VolumeDown(*) {
    Send("{Volume_Down}")
}

VolumeMute(*) {
    Send("{Volume_Mute}")
}

MediaPlayPause(*) {
    Send("{Media_Play_Pause}")
}

MediaNext(*) {
    Send("{Media_Next}")
}

MediaPrev(*) {
    Send("{Media_Prev}")
}
