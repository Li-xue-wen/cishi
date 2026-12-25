--[[
@module  rtc_app
@summary RTC定位主应用模块 - 协调GPS/LBS定位和NTRIP客户端
@version 1.0
@date    2026.08.05
@author  用户
@usage
本文件为RTC定位系统主应用模块，核心业务逻辑为：
1、初始化UART与RT-625N模块通信；
2、初始化LBS基站定位作为GPS备选；
3、启动NTRIP客户端连接千寻服务器；
4、定位优先级：GPS > LBS > 无定位
   - GPS有效时，发送GPS的GPGGA到千寻服务器
   - GPS无效但LBS有效时，发送LBS构建的GPGGA到千寻服务器
   - 两者都无效时，断开NTRIP连接，等待定位恢复后重连
5、将NTRIP收到的RTCM差分数据转发给UART发送给RT-625N；
6、通过LED指示系统运行状态；

数据流向：
① RT-625N → UART → rtc_app解析GPGGA（GPS定位）
② rtc_app → ntrip_client → 千寻服务器（发送GPGGA）
③ 千寻服务器 → ntrip_client → rtc_app接收RTCM
④ rtc_app → uart_comm → RT-625N（发送RTCM进行RTK解算）

备选定位：
① Air8000 → LBS服务器 → rtc_app获取LBS坐标
② rtc_app构建GPGGA → ntrip_client → 千寻服务器
]]

local rtc_app = {}
local config = require("rtc_config")
local uart_comm = require("uart_comm")
local ntrip_client = require("ntrip_client")
local lbs_loc = require("lbs_loc")
local mqtt_report = require("mqtt_report")

-- 系统状态
local sys_state = {
    uart_ready = false,
    ntrip_connected = false,
    gps_valid = false,
    lbs_valid = false,
    positioning_valid = false,  -- GPS或LBS任一有效
    rtcm_forwarding = false,
    fix_quality = 0,
    last_quality = -1,          -- 上次的定位质量，用于检测变化
    current_source = "none",    -- 当前定位来源："gps" / "lbs" / "none"
    led_state = "off",
}

----------------------------------------------------------------------
-- 系统状态LED控制
----------------------------------------------------------------------
local function led_init()
    local led_gpio = config.system.led_gpio
    gpio.setup(led_gpio, 0)
end

local function led_set(state)
    local led_gpio = config.system.led_gpio
    sys_state.led_state = state
    if state == "on" then
        gpio.set(led_gpio, 1)
    else
        gpio.set(led_gpio, 0)
    end
end

local function led_blink_task()
    while true do
        if sys_state.ntrip_connected and sys_state.gps_valid then
            -- RTC定位成功（GPS有效+NTRIP已连接）：快闪200ms
            led_set("on")
            sys.wait(200)
            led_set("off")
            sys.wait(800)
        elseif sys_state.ntrip_connected and sys_state.lbs_valid then
            -- LBS备选定位+NTRIP已连接：中速闪500ms
            led_set("on")
            sys.wait(500)
            led_set("off")
            sys.wait(1500)
        elseif sys_state.positioning_valid then
            -- 有定位但NTRIP未连接：慢闪1秒
            led_set("on")
            sys.wait(1000)
            led_set("off")
            sys.wait(1000)
        else
            -- 无定位：双闪
            led_set("on")
            sys.wait(100)
            led_set("off")
            sys.wait(100)
            led_set("on")
            sys.wait(100)
            led_set("off")
            sys.wait(1700)
        end
    end
end

----------------------------------------------------------------------
-- 更新定位有效性状态
-- 优先级：GPS > LBS > 无
----------------------------------------------------------------------
local function update_positioning_status()
    local was_valid = sys_state.positioning_valid

    -- GPS优先
    if sys_state.gps_valid then
        sys_state.positioning_valid = true
        sys_state.current_source = "gps"
    elseif sys_state.lbs_valid then
        sys_state.positioning_valid = true
        sys_state.current_source = "lbs"
    else
        sys_state.positioning_valid = false
        sys_state.current_source = "none"
    end

    -- 状态变化时通知NTRIP客户端
    if sys_state.positioning_valid ~= was_valid then
        ntrip_client.set_positioning_valid(sys_state.positioning_valid)
    end
end

----------------------------------------------------------------------
-- 选择最佳GGA数据并发送给NTRIP客户端
-- 优先GPS，其次LBS
----------------------------------------------------------------------
local function update_best_gga()
    if sys_state.gps_valid then
        -- GPS有效，使用GPS数据
        local gga = uart_comm.get_gga()
        if gga then
            ntrip_client.send_gga(gga)
            return
        end
    end

    -- GPS无效，尝试LBS
    if sys_state.lbs_valid then
        local gga = lbs_loc.get_gga()
        if gga then
            ntrip_client.send_gga(gga)
            log.info("rtc_app", "使用LBS定位数据作为备选")
            return
        end
    end

    -- 两者都无效，清除GGA
    log.warn("rtc_app", "GPS和LBS均无有效定位数据")
end

----------------------------------------------------------------------
-- RTCM数据接收处理（从NTRIP服务器接收，转发给RT-625N）
----------------------------------------------------------------------
local function on_rtcm_data(data)
    if not data or #data == 0 then return end

    sys_state.rtcm_forwarding = true
    local result = uart_comm.send_rtcm(data)
    if not result then
        log.error("rtc_app", "RTCM转发失败")
    end
end

----------------------------------------------------------------------
-- GPGGA数据接收处理（从UART接收GPS有效GPGGA）
----------------------------------------------------------------------
local function on_gga_ready(gga)
    if not gga then return end

    local q = gga.quality or 0
    sys_state.fix_quality = q
    ntrip_client.send_gga(gga)
    mqtt_report.update_gps(gga)

    -- 检测定位类型变化，只在变化时打印醒目的日志
    if q ~= sys_state.last_quality then
        sys_state.last_quality = q

        if q == 0 then
            log.warn("rtc_app", ">>> GPS未定位")
            mqtt_report.clear_gps()
        elseif q == 1 then
            log.info("rtc_app", ">>> 单点定位 q=1 (米级精度)")
        elseif q == 2 then
            log.info("rtc_app", ">>> 差分定位 DGPS q=2 (亚米级)")
        elseif q == 4 then
            log.info("rtc_app", "★★★ RTK固定解 q=4 (厘米级精度) ★★★")
        elseif q == 5 then
            log.info("rtc_app", ">>> RTK浮点解 q=5 (分米级精度)")
        end
    end
end

----------------------------------------------------------------------
-- 持续状态监控任务
-- 每5秒打印一次系统状态
----------------------------------------------------------------------
local function status_monitor_task()
    sys.wait(3000)
    while true do
        local net_ok = socket.adapter(socket.dft()) ~= nil
        local net_state = net_ok and "就绪" or "未就绪"
        local gps = uart_comm.get_gga()
        local lbs = lbs_loc.get_gga()
        local src = sys_state.current_source
        local src_name = src == "gps" and "GPS" or (src == "lbs" and "LBS" or "无")
        local mqtt_ok, msg_cnt = mqtt_report.get_status()
        
        log.info("状态 | 4G:" .. net_state .. " | NTRIP:" .. (sys_state.ntrip_connected and "ON" or "OFF") .. " | MQTT:" .. (mqtt_ok and "ON(" .. msg_cnt .. ")" or "OFF") .. " | 源:" .. src_name)
        
        if gps then
            local q = sys_state.fix_quality
            local qname = q == 0 and "未定位" or q == 1 and "单点" or q == 2 and "DGPS" or q == 4 and "RTK固定★" or q == 5 and "RTK浮点" or ("q="..q)
            log.info("GPS", string.format("lat=%.6f lon=%.6f q=%d(%s) sats=%d", gps.lat, gps.lon, q, qname, gps.num_sats or 0))
        else
            log.info("GPS", "未定位")
        end
        
        if lbs then
            log.info("LBS", string.format("lat=%.6f lon=%.6f", lbs.lat, lbs.lon))
        else
            log.info("LBS", "未定位")
        end
        
        sys.wait(5000)
    end
end

----------------------------------------------------------------------
-- 系统初始化与主任务
----------------------------------------------------------------------
local function rtc_init()
    log.info("rtc_app", "========== RTC定位系统启动 ==========")
    log.info("rtc_app", "NTRIP服务器:", config.ntrip.server_addr, config.ntrip.server_port)
    log.info("rtc_app", "UART:", config.uart.id, config.uart.baudrate)

    -- 初始化LED
    led_init()

    -- 初始化UART（与RT-625N通信）
    uart_comm.init()
    sys_state.uart_ready = true
    log.info("rtc_app", "UART初始化完成")

    -- 初始化LBS基站定位
    lbs_loc.init()
    log.info("rtc_app", "LBS基站定位已启动")

    -- 启动NTRIP客户端
    ntrip_client.start()
    log.info("rtc_app", "NTRIP客户端已启动")

    -- ========== 事件订阅 ==========

    -- RTCM差分数据（NTRIP → UART → RT-625N）
    sys.subscribe("RTCM_DATA", on_rtcm_data)

    -- GPS GPGGA数据（UART解析成功）
    sys.subscribe("GPGGA_READY", on_gga_ready)

    -- GPS定位状态变化
    sys.subscribe("GPS_VALID", function()
        sys_state.gps_valid = true
        log.info("rtc_app", ">>> GPS定位有效")
        update_positioning_status()
        update_best_gga()
    end)

    sys.subscribe("GPS_INVALID", function()
        sys_state.gps_valid = false
        log.warn("rtc_app", ">>> GPS定位失效")
        update_positioning_status()
        update_best_gga()
    end)

    -- LBS定位状态变化
    sys.subscribe("LBS_VALID", function()
        sys_state.lbs_valid = true
        log.info("rtc_app", ">>> LBS基站定位有效")
        local lbs_gga = lbs_loc.get_gga()
        if lbs_gga then
            mqtt_report.update_lbs(lbs_gga)
        end
        update_positioning_status()
        update_best_gga()
    end)

    sys.subscribe("LBS_INVALID", function()
        sys_state.lbs_valid = false
        log.warn("rtc_app", ">>> LBS基站定位失效")
        mqtt_report.clear_lbs()
        update_positioning_status()
        update_best_gga()
    end)

    -- NTRIP连接状态
    sys.subscribe("NTRIP_CONNECTED", function()
        sys_state.ntrip_connected = true
        log.info("rtc_app", "NTRIP已连接")
    end)

    sys.subscribe("NTRIP_DISCONNECTED", function()
        sys_state.ntrip_connected = false
        sys_state.rtcm_forwarding = false
        log.warn("rtc_app", "NTRIP已断开")
    end)

    -- 启动LED状态指示任务
    sys.taskInit(led_blink_task)

    -- 启动MQTT上报模块
    mqtt_report.init()
    log.info("rtc_app", "MQTT上报模块已启动")

    -- 启动持续状态监控任务（每5秒打印系统状态）
    sys.taskInit(status_monitor_task)
    log.info("rtc_app", "状态监控任务已启动")

    log.info("rtc_app", "========== 系统初始化完成 ==========")
end

----------------------------------------------------------------------
-- 对外接口
----------------------------------------------------------------------

-- 启动RTC应用
function rtc_app.start()
    sys.taskInit(rtc_init)
end

return rtc_app
