PROJECT = "air780ehu_gnss"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

-- 优友互联测试卡按ICCID前缀选择APN，未提供用户名和密码时禁用鉴权。
local apnRules = {
    {prefix = "893108", apn = "fast.m2m"},
    {prefix = "8985", apn = "mobile"}
}

sys.taskInit(function()
    local iccid
    for _ = 1, 30 do
        iccid = mobile.iccid()
        if iccid and #iccid >= 4 then
            break
        end
        sys.wait(1000)
    end

    if not iccid or #iccid < 4 then
        log.warn("APN", "未读取到ICCID，使用模组默认APN")
        return
    end

    local selectedApn
    local selectedPrefix
    for _, rule in ipairs(apnRules) do
        if iccid:sub(1, #rule.prefix) == rule.prefix then
            selectedApn = rule.apn
            selectedPrefix = rule.prefix
            break
        end
    end

    if not selectedApn then
        log.warn("APN", "未匹配的测试卡前缀", iccid:sub(1, 6), "使用模组默认APN")
        return
    end

    log.info("APN", "匹配测试卡", selectedPrefix, selectedApn)
    mobile.flymode(0, true)
    mobile.apn(0, 1, selectedApn, "", "", nil, 0)
    mobile.flymode(0, false)
    log.info("APN", "配置已下发，等待重新入网", selectedApn)
end)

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
log.info("main", "air780ehu_gnss")

require "gnss"

sys.publish("sys_startGPS",1)

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

