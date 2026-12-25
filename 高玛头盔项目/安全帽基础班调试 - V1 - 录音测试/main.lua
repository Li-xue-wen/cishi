PROJECT = "air700ech"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

-- 跨模块共享的设备状态（心跳 01 类型要用）
--   motion : 0 = 静止, 1 = 运动（初始化/传感器未就绪保守也记 1）
--   wear   : 0 = 未佩戴, 1 = 已佩戴
-- 在 require 任何业务模块之前初始化，避免加载顺序问题
_G.helmet_status = _G.helmet_status or { motion = 1, wear = 1 }

  
-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

require "fota"
require "flashled"
app = require "app"

protocols=require "protocols"
system_cfg=require "system_cfg"
mqttfun=require("mqttfun")

if wdt then
    --添加硬狗防止程序卡死，在支持的设备上启用这个功能
    wdt.init(9000)--初始化watchdog设置为9s
    sys.timerLoopStart(wdt.feed, 3000)--3s喂一次狗
end
log.info("main", "air700ech")

require "keybord"
require "gnss"
require "imu"
require "wifi_bw20"
require "lbs"

exaudio = require "exaudio"

app.voice_set()

app.audio_play("开机")

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

