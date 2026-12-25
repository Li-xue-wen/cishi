PROJECT = "AIR8000_SmartBadge"
VERSION = "001.000.005"

log.info("main", PROJECT, VERSION)

-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

require "fota"

protocols=require "protocols"
system_cfg=require "system_cfg"
mqttfun=require("mqttfun")
require "keybord"
if wdt then
    --添加硬狗防止程序卡死，在支持的设备上启用这个功能
    wdt.init(9000)--初始化watchdog设置为9s
    sys.timerLoopStart(wdt.feed, 3000)--3s喂一次狗
end

log.info("main", "AIR8000_SmartBadge")

require "gnss"
-- require "blescan"
require "wifiscan"

exaudio = require "exaudio"

-- 初始化音频硬件
exaudio.setup({
    model = "es8311",   -- 也可能是 "es8211"
    i2c_id = 1,         -- 你的I2C号
    pa_ctrl = 160,       -- 功放管脚
    dac_ctrl = 18        -- 编解码芯片电源管脚
})

app = require "app"

app.audio_play("欢迎使用智慧胸牌")

-- require "low_power"

-- 加载 VoLTE 通话模块（来电自动接听）
require "cc_app"

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

