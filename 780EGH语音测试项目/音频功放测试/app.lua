-- 音频播报模块（仅保留 TTS 播报功能）
local pa_ctrl = gpio.setup(17, 1)
local audio_power = gpio.setup(16, 1)

-- 上电打开编解码电源
sys.taskInit(function()
    audio_power(1)
end)

function audio_play(text)
    exaudio.play_start({
        type = 1,               -- TTS播放
        content = text,         -- 要播的文字
        cbfnc = function(event)
            if event == exaudio.PLAY_DONE then
                log.info("tts", "播放完毕")
                pa_ctrl(0)
            end
        end
    })
end

return {
    audio_play = audio_play
}
