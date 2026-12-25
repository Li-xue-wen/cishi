local m_power_en = gpio.setup(21,0, gpio.PULLUP)
local s_power_en = gpio.setup(22,0, gpio.PULLUP)
local gps_en = gpio.setup(3,0, gpio.PULLUP)
local pa_ctrl = gpio.setup(4,0, gpio.PULLUP)

m_power_en(0)
s_power_en(1)
gps_en(1)

local audio_playing_flag = false

function audio_play(text)
    if audio_playing_flag then return end
    audio_playing_flag = true

    exaudio.setup({
        model = "es8311",
        i2c_id = 1,
        pa_ctrl = 4,
        dac_ctrl = 22
    })

    exaudio.play_start({
    type = 1,               -- TTS播放
    content = text,         -- 要播的文字
    cbfnc = function(event)
        if event == exaudio.PLAY_DONE then
            log.info("tts", "播放完毕")
            pa_ctrl(0)
            audio_playing_flag = false
            -- sys.publish("power_en",2,0)
        end
    end
    })
end

local function is_audio_playing()
    return audio_playing_flag
end

local function process_channel(channel_samples, tag)
    if #channel_samples > 2 then
        -- 升序排序
        table.sort(channel_samples)

        -- 创建剔除极值后的新数组
        local trimmed = {}
        for i = 2, #channel_samples-1 do
            table.insert(trimmed, channel_samples[i])
        end

        -- 计算平均值
        local sum = 0
        for _, v in ipairs(trimmed) do
            sum = sum + v
        end
        local avg_value = sum / #trimmed

        -- 根据tag进行不同处理  
        if tag == "CPU TEMP" then  
            log.info(tag, string.format("温度值: %.2f ℃(样本数:%d)", avg_value/1000, #trimmed+2))  
        else  
            log.info(tag, string.format("处理值: %.2f mV (样本数:%d)", avg_value, #trimmed+2)) 
        end  

        -- -- 格式化输出
        -- log.info(tag, string.format("处理值: %.2f mV (样本数:%d)", avg_value, #trimmed+2))
    else
        log.info(tag, "样本不足无法处理")
    end
end

function voice_set()
    s_power_en(1)
    -- 固定音量为60，取消ADC采集控制
    audio.vol(MULTIMEDIA_ID, 60)
    -- s_power_en(0)
end

sys.subscribe("power_en", function(id,state)
    if id == 1 then
        if state == 1 then
            log.info("开启wifi外设电源")
            m_power_en(1)
        else
            log.info("关闭wifi外设电源")
            m_power_en(0)
        end
    elseif id == 2 then
        if state == 1 then
            log.info("开启传感器外设电源")
            s_power_en(1)
        else
            log.info("关闭传感器外设电源")
            s_power_en(0)
        end
    end

end)

return {
    audio_play=audio_play,
    is_audio_playing=is_audio_playing,
    voice_set=voice_set
}
