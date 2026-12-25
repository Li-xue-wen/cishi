PROJECT = "air780ehg_gnss"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

require "fota"

require "flashled"
protocols=require "protocols"
system_cfg=require "system_cfg"
mqttfun=require("mqttfun")

if wdt then
    --添加硬狗防止程序卡死，在支持的设备上启用这个功能
    wdt.init(9000)--初始化watchdog设置为9s
    sys.timerLoopStart(wdt.feed, 3000)--3s喂一次狗
end
log.info("main", "air780ehg_gnss")

require "gnss"

-- ==================== 语音播报配置 ====================
-- 780EGH 开发板：PA=GPIO2(pin23), DAC=GPIO27(pin16), I2C1
local exaudio = require("exaudio")

local PA_PIN = 2
local DAC_PIN = 27

-- dac_delay 自适应：固件≥V2026 单位是100ms，旧固件单位是1ms
-- 10(1000ms)：兼顾起步速度与功放建立时间
local set_dac_delay = 11
do
    local ver = rtos.version() or ""
    local v = tonumber(ver:match("V(%d+)")) or 0
    if v < 2026 then
        set_dac_delay = 1100
    end
end

local audio_setup_param = {
    model = "es8311",
    i2c_id = 1,
    dac_delay = set_dac_delay,
    pa_ctrl = PA_PIN,
    dac_ctrl = DAC_PIN,
    audio_mode = "auto"
}

local function play_end(event)
    if event == exaudio.PLAY_DONE then
        log.info("VOICE", "播报完成")
        exaudio.play_stop({type = 1})
    end
end

-- 供其它模块调用的同步播报接口：调用后阻塞到播报结束（或超时）才返回
-- 用法：audio_play_text("关机", 6000)
function audio_play_text(text, timeout_ms)
    -- 通话中跳过 TTS，避免和 cc 抢 I2S 通道
    if cc and cc.quality and cc.quality() > 0 then
        log.warn("VOICE", "通话中，跳过播报", text)
        return
    end
    if not exaudio.is_end() then
        exaudio.play_stop({type = 1})   -- 当前有音频在播，先停掉
        sys.wait(200)
    end
    local ok = exaudio.play_start({
        type = 1,
        content = text,
        cbfnc = function(event)
            if event == exaudio.PLAY_DONE then
                sys.publish("audio_play_done")
            end
        end
    })
    if ok then
        sys.waitUntil("audio_play_done", timeout_ms or 5000)
    end
end

sys.taskInit(function()
    sys.wait(100)  -- 缩短等待，让播报尽早开始
    log.info("VOICE", "初始化音频系统")
    if not exaudio.setup(audio_setup_param) then
        log.error("VOICE", "exaudio.setup 失败")
        return
    end
    exaudio.vol(65)
    exaudio.mic_vol(90)          -- 通话麦克风音量
    sys.publish("audio_ready")   -- 通知 cc_app：音频已就绪，可以初始化通话
    log.info("VOICE", "开始播报")
    exaudio.play_start({
        type = 1,
        content = "欢迎使用老人定位器",
        cbfnc = play_end
    })
end)

-- 加载 VoLTE 通话模块（来电自动接听）
require "cc_app"

sys.publish("sys_startGPS",1)

-- require "low_power"

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

