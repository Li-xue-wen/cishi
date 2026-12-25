--[[
@module  main
@summary AIR780EGH 语音功能测试（仅开机TTS播报）
@version 1.1
@date    2026.09.30
@注意    使用官方默认 exaudio 库，烧录时 Luatools 必须勾选"添加默认lib"
]]

-- ==================== 项目配置信息 ====================
PROJECT = "780EGH_VOICE"
VERSION = "001.000.002"

-- ==================== 模块导入 ====================
local sys = require("sys")
local exaudio = require("exaudio")   -- 官方默认库，非本地文件

-- ==================== 音频配置 ====================
-- 自定义板子接线：
--   pin23 / GPIO2  -> PA_EN    功放使能
--   pin16 / GPIO27 -> 8311_EN  ES8311电源使能
--   pin66/67       -> I2C1 SDA/SCL（ES8311控制）
--   pin26/30/31/33 -> I2S MCLK/BCLK/LRCK/DOUT
local I2C_ID = 1
local PA_PIN = 2
local DAC_PIN = 27

-- dac_delay 自适应：固件≥V2026 单位是100ms，旧固件单位是1ms
local set_dac_delay = 6
do
    local ver = rtos.version() or ""
    local v = tonumber(ver:match("V(%d+)")) or 0
    if v < 2026 then
        set_dac_delay = 600
    end
end

local audio_setup_param = {
    model = "es8311",       -- 音频编解码型号
    i2c_id = I2C_ID,        -- I2C1
    dac_delay = set_dac_delay,  -- DAC启动前冗余时间，防止第一个字播不出来
    pa_ctrl = PA_PIN,       -- 功放使能 GPIO2
    dac_ctrl = DAC_PIN,     -- ES8311电源使能 GPIO27
    audio_mode = "auto"     -- 当前固件仅支持旧音频框架（13/113号固件才有new框架）
}

-- 播放结束回调
local function play_end(event)
    if event == exaudio.PLAY_DONE then
        log.info("VOICE", "播放完成 is_end=" .. tostring(exaudio.is_end()))
        exaudio.play_stop({type = 1})
    end
end

-- ==================== 开机语音播报任务 ====================
sys.taskInit(function()
    log.info("VOICE", "启动语音播报任务，dac_delay=" .. set_dac_delay)
    sys.wait(500)

    log.info("VOICE", "初始化音频系统 PA=GPIO" .. PA_PIN .. " DAC=GPIO" .. DAC_PIN)
    if not exaudio.setup(audio_setup_param) then
        log.error("VOICE", "exaudio.setup 失败")
        return
    end
    log.info("VOICE", "音频系统初始化完成")

    exaudio.vol(50)
    log.info("VOICE", "音量设置为 75")

    local text = "欢迎使用语音功能测试"
    log.info("VOICE", "开始播报: " .. text)
    exaudio.play_start({
        type = 1,            -- 1=TTS
        content = text,
        cbfnc = play_end
    })
end)

-- ==================== 主循环 ====================
sys.run()
