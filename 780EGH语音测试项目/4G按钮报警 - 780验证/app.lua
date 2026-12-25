local pa_ctrl = gpio.setup(2, 0, gpio.PULLUP)

function audio_play(text)
    exaudio.setup({
        model = "es8311",
        i2c_id = 1,
        pa_ctrl = 2,
        dac_ctrl = 27
    })
    
    -- 设置音量为50
    exaudio.vol(50)
    log.info("audio", "音量已设置为50")

    exaudio.play_start({
        type = 1,
        content = text,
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
