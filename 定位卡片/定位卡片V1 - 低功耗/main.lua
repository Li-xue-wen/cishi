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
    -- 休眠期间 CPU 停止无法喂狗，改用任务方式：休眠时不再设短定时器
    sys.taskInit(function()
        while true do
            if _G.lp_sleeping and _G.lp_dog_off then
                -- 硬狗已关闭，等唤醒消息，避免 3 秒定时器把 CPU 唤醒
                sys.waitUntil("lp_wake", 10 * 60 * 1000)
            else
                sys.wait(3000)
                wdt.feed()
            end
        end
    end)
end
log.info("main", "air780ehg_gnss")

require "gnss"

-- GPS 由 low_power 流程控制，不再开机自动开启

-- 定时休眠唤醒
require "low_power"

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

