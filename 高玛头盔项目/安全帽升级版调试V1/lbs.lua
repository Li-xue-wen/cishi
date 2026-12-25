-- LBS 基站定位上报
-- 结构对齐：心跳（mqttfun beatId） / GPS（gnss gps_push_timer） 模式
--   句柄  +  sys.subscribe("lbspush", restart)  →  和心跳、GPS 完全一致
-- 注意：do_lbs_once 内部 lbsLoc2.request() 会 yield（等DNS/TCP/HTTP），
--   所以定时器回调里必须用 sys.taskInit 包一层协程，不能直接跑（否则 attempt to yield from outside a coroutine）

local lbsLoc2 = require("lbsLoc2")

local lbs_timer = nil   -- LBS 定时上报句柄（对应心跳 beatId / GPS gps_push_timer）

-- ========== 单次 LBS 查询 + 上报函数（只能在 task 协程里调用！） ==========
local function do_lbs_once()
    if not mobile then
        log.warn("lbs", "mobile 库不可用，跳过 LBS")
        return
    end
    local lat, lng = lbsLoc2.request(5000)
    if lat and lng then
        lat = tonumber(lat)
        lng = tonumber(lng)
        log.info("lbs", "LBS定位成功", lat, lng)
        if protocols and protocols.pushLbsData then
            protocols.pushLbsData(lat, lng)
        end
    else
        log.warn("lbs", "LBS定位失败")
    end
end

-- ========== 启动/重启 LBS 定时上报（完全对齐 heartpush/gpspush 重启逻辑） ==========
local function restart_lbs_timer()
    -- 1. 停掉旧定时器（同心跳 beatId / GPS gps_push_timer 的 stop 逻辑）
    if lbs_timer then
        sys.timerStop(lbs_timer)
        lbs_timer = nil
    end

    -- 2. 读最新间隔
    local interval = 0
    if system_cfg and system_cfg.pushTime and system_cfg.pushTime.lbsTime then
        interval = tonumber(system_cfg.pushTime.lbsTime) or 0
    end

    -- 3. 0 = 关闭
    if interval <= 0 then
        log.info("lbs", "LBS上报已关闭 (lbsTime=" .. tostring(interval) .. ")")
        return
    end

    -- 4. 范围兜底：0~300
    if interval > 300 then interval = 300 end

    -- 5. 启动定时器（外部形态和心跳/GPS完全一致：句柄 + timerLoopStart）
    --    区别仅在回调里用 sys.taskInit() 包装真正的上报函数（规避非协程yield崩溃）
    log.info("lbs", "启动LBS定时上报，间隔", interval, "秒")
    sys.taskInit(do_lbs_once)                                                        -- 立即 1 次
    lbs_timer = sys.timerLoopStart(function() sys.taskInit(do_lbs_once) end,         -- 循环：回调包协程，和 pushBeatData/push_gps_report 同地位
                                     interval * 1000)
end

-- ========== 动态调整 LBS 上报间隔（和 heartpush/gpspush 订阅完全对称） ==========
sys.subscribe("lbspush", function()
    log.info("subscribe lbspush", "LBS上报间隔重新应用",
             tostring((system_cfg and system_cfg.pushTime and system_cfg.pushTime.lbsTime) or 0) .. "s")
    restart_lbs_timer()
end)

-- ========== 启动入口：等网络 + fskv 读好，应用初始配置 ==========
sys.taskInit(function()
    -- 等 4G 网络就绪
    while not socket.adapter() do
        log.info("lbs", "等待网络连接...")
        sys.waitUntil("IP_READY", 30000)
    end
    sys.wait(4000)   -- 等 system_cfg 的 fskv 读取完（3s+1s 冗余）
    restart_lbs_timer()
end)
