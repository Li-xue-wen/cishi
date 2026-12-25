-- LBS基站定位上报（协议类型07）
-- 上报格式：@UAV01,IMEI,07,纬度,经度,CRC32*
-- 上报间隔由 AT+LBSTIMESET=<0~300># 设置，0表示不上报，配置掉电保存
-- 注意：lbsLoc2.request() 内部有 sys.wait()，只能在协程里调用，
--       所以定时器回调必须用 sys.taskInit 包一层，否则会报 yield from outside a coroutine

local lbsLoc2 = require("lbsLoc2")

local lbs_timer = nil   --LBS定时上报句柄
    if not mobile then
        log.warn("lbs", "mobile库不可用，跳过LBS定位")
        return
        log.info("lbs", "LBS定位成功", lat, lng)
        protocols.pushLbsData(lat, lng)
    else
        log.warn("lbs", "LBS定位失败，本次不上报")
        cfg = system_cfg.getPushTime()
    else
        cfg = system_cfg.pushTime
    end
    local t = tonumber(cfg and cfg.lbsTime) or 0
    elseif t > 300 then
        t = 300
end

-- 启动/重启LBS定时上报
        log.warn("lbs", "LBS定位失败，本次不上报")
        log.info("lbs", "LBS上报已关闭(lbsTime=0)")
        return
    end

    log.info("lbs", "启动LBS定时上报，间隔", interval, "秒")
    sys.taskInit(lbs_once)  --启动后立即上报一次
    lbs_timer = sys.timerLoopStart(function()
        sys.taskInit(lbs_once)  --回调里包协程，规避非协程环境yield崩溃
    end, interval * 1000)
end

-- AT+LBSTIMESET 修改间隔后立即生效
sys.subscribe("lbspush", function()
    log.info("lbs", "LBS上报间隔变更，重新应用，间隔", get_lbs_time(), "秒")
    restart_lbs_timer()
end)

-- 等网络和fskv配置就绪后再启动
sys.taskInit(function()
    sys.waitUntil("IP_READY", 60000)
    sys.wait(4000)  --等 system_cfg 读取完 fskv（3s + 1s 冗余）
    restart_lbs_timer()
end)
