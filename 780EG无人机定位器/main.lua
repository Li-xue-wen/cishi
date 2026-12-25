-- LuaTools需要PROJECT和VERSION这两个信息
PROJECT = "4G_780EG_GPS_TAG"
VERSION = "1.0.4"

PRODUCT_KEY = "lv0Ov9N1HsCqPBlBiMSRSIHiAxzsGRiP"

-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

libnet = require "libnet"
libfota = require "libfota"

log.info("fota", "version", VERSION)

local alarmState=0
local netWorkRun = 1

-- Air780E的AT固件默认会为开机键防抖, 导致部分用户刷机很麻烦
if rtos.bsp() == "EC618" and pm and pm.PWK_MODE then
    pm.power(pm.PWK_MODE, false)
end

-- 使用合宙iot平台进行升级
libfota.request(fota_cb)
sys.timerLoopStart(libfota.request, 3600000, fota_cb)

require "flashled"
protocols=require "protocols"
system_cfg=require "system_cfg"
mqttfun=require("mqttfun")
require "keybord"

require "gps"

sys.subscribe("SLEEP_AUTO", function()
    log.info("SLEEP_AUTO","进入休眠")

    pm.power(pm.GPS, false)
    local io_wifi = gpio.setup(16,1, gpio.PULLUP)
    io_wifi(1)

    -- 请求进入休眠模式
    --[[
    IDLE   正常运行,就是无休眠
    LIGHT  轻休眠, CPU停止, RAM保持, 外设保持, 可中断唤醒. 部分型号支持从休眠处继续运行
    DEEP   深休眠, CPU停止, RAM掉电, 仅特殊引脚保持的休眠前的电平, 大部分管脚不能唤醒设备.
    HIB    彻底休眠, CPU停止, RAM掉电, 仅复位/特殊唤醒管脚可唤醒设备.
    ]]
    pm.request(pm.HIB)
    if pm.check() then
        log.info("pm", "it is ok to hib")
    else
        -- 对应EC618系列(Air780E/Air700E等), 该操作会关闭USB通信
        pm.force(pm.HIB) -- 强制休眠
        -- 唤醒后如需开启USB, 请打开USB电压
        --sys.wait(100)
        --pm.power(pm.USB, true)
    end
end)

pm.ioVol(pm.IOVOL_ALL_GPIO, 3300)    -- 所有GPIO高电平输出3.3V


-- local io_wifi = gpio.setup(32,1, gpio.PULLUP)
-- local io_wifi = gpio.setup(12,1, gpio.PULLUP)
-- local io_wifi = gpio.setup(16,1, gpio.PULLUP)


-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!
