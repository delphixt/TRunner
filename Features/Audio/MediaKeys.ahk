; ============================================================
; Features/Audio/MediaKeys.ahk — 音量与媒体键
;
; 音量与媒体键独立成模块，由入口文件 #Include 组装；
; 老配置里绑定"音量增加/媒体播放"等函数的扇区仍可继续使用。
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
