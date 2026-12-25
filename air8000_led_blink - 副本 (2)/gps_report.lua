--[[
@module  gps_report
@summary GNSS定位采集与MQTT上报（协议参考安全头盔项目）
@version 1.0
@date    2026.12.23
@usage
1、等待4G网络就绪后，通过exgnss扩展库开启Air8000内置GNSS定位
2、仅当GPS定位成功时，按固定间隔组装协议帧并通过MQTT上报
3、协议格式（与安全头盔项目一致）：
   @SAH01,<IMEI>,02,<纬度>,<N/S>,<经度>,<E/W>,<速度>,<航向>,<海拔>,<卫星数>,<CRC32>*
   CRC32 的计算范围为 <IMEI>,02,<数据部分>
]]

local exgnss = require("exgnss")
local mqtt_client = require("mqtt_config")

-- ==================== 上报协议配置 ====================
local PROTOCOL_START = "@SAH01"    -- 协议起始标识
local FRAME_TYPE_GPS = "02"        -- GPS数据帧类型
local GPS_REPORT_INTERVAL = 10     -- GPS上报间隔（秒）

-- ==================== GPS状态变量 ====================
local gps_fixed = false            -- GPS是否已定位
local gps_lat = nil                -- 纬度（度分格式）
local gps_lng = nil                -- 经度（度分格式）
local gps_speed = nil              -- 速度（km/h）
local gps_course = nil             -- 航向（度）
local gps_alt = nil                -- 海拔（米）
local gps_satellites = nil         -- 卫星数量

-- 将度分格式（dddmm.mmmm）转换为十进制度字符串
-- @param deg 度分格式数值
-- @return string 十进制度字符串（保留7位小数）
local function deg_to_dd(deg)
    if not deg or deg == 0 then
        return "0.0000000"
    end
    local abs_deg = math.abs(deg)
    local dd
    if abs_deg > 1000 then
        local d = math.floor(abs_deg / 100)
        local m = abs_deg - d * 100
        dd = d + m / 60
    else
        dd = abs_deg
    end
    return string.format("%.7f", dd)
end

-- 计算CRC32校验值
-- @param data 待计算的数据字符串
-- @return string 8位十六进制校验值
local function calculate_crc32(data)
    return string.format("%08x", crypto.crc32(data))
end

-- GNSS定位状态回调
-- @param event "FIXED"=定位成功，"LOSE"=定位丢失
local function gnss_state(event, ticks)
    log.info("GPS", "状态变化", event)
    if event == "FIXED" then
        gps_fixed = true
        local rmc = exgnss.rmc(0)
        if rmc then
            gps_lat = rmc.lat
            gps_lng = rmc.lng
            gps_speed = rmc.speed
            gps_course = rmc.course
        end
        local gga = exgnss.gga(0)
        if gga then
            gps_alt = gga.altitude              -- 海拔（米）
            gps_satellites = gga.satellites_tracked  -- 参与定位的卫星数量
        end
    elseif event == "LOSE" then
        gps_fixed = false
        log.warn("GPS", "定位丢失")
    end
end

sys.subscribe("GNSS_STATE", gnss_state)

-- ==================== GNSS初始化任务 ====================
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    sys.wait(2000)

    exgnss.setup({
        gnssmode = 1,        -- 1=卫星全定位（GPS+北斗）
        agps_enable = true,  -- 开启AGPS加快首次定位
        debug = false,
    })
    exgnss.open(exgnss.DEFAULT, { tag = "gps_report_app" })

    log.info("GPS", "GNSS已开启，等待定位...")
end)

-- ==================== GPS数据上报任务 ====================
-- 帧格式：@SAH01,<IMEI>,02,<纬度>,<N/S>,<经度>,<E/W>,<速度>,<航向>,<海拔>,<卫星数>,<CRC32>*
sys.taskInit(function()
    while true do
        sys.wait(GPS_REPORT_INTERVAL * 1000)

        if not mqtt_client.is_ready() then
            log.info("GPS", "MQTT未连接，跳过本次上报")
        elseif not gps_fixed then
            log.info("GPS", "未定位，跳过本次上报")
        else
            local imei = mobile.imei() or "000000000000000"

            -- 实时刷新一次定位数据：GNSS_STATE=FIXED 事件触发时 GGA 可能还未解析到
            local rmc = exgnss.rmc(0)
            if rmc then
                gps_lat = rmc.lat
                gps_lng = rmc.lng
                gps_speed = rmc.speed
                gps_course = rmc.course
            end
            local gga = exgnss.gga(0)
            if gga then
                gps_alt = gga.altitude
                gps_satellites = gga.satellites_tracked
            end

            -- 经纬度转换为十进制度（7位小数）+ 半球标识
            local lat_str = deg_to_dd(gps_lat)
            local lat_hemisphere = (gps_lat or 0) >= 0 and "N" or "S"
            local lng_str = deg_to_dd(gps_lng)
            local lng_hemisphere = (gps_lng or 0) >= 0 and "E" or "W"

            -- 速度 km/h -> knots，航向限幅
            local gps_speed_knots = (gps_speed or 0) * 1.94384
            local speed_str = string.format("%.1f", math.min(math.max(gps_speed_knots, 0), 999.9))
            local course_str = string.format("%.1f", math.min(math.max(gps_course or 0, 0), 359.9))

            -- 海拔（5位小数）与卫星数
            local alt_str = string.format("%.5f", gps_alt or 0)
            local sats_str = string.format("%d", gps_satellites or 0)

            -- 组装数据部分：纬度,半球,经度,半球,速度,航向,海拔,卫星数
            local data_part = string.format("%s,%s,%s,%s,%s,%s,%s,%s",
                lat_str, lat_hemisphere, lng_str, lng_hemisphere, speed_str, course_str, alt_str, sats_str)

            -- 计算CRC32并组装完整帧
            local crc = calculate_crc32(string.format("%s,%s,%s", imei, FRAME_TYPE_GPS, data_part))
            local gps_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_GPS, data_part, crc)

            mqtt_client.publish(mqtt_client.topic, gps_msg, 1)
            log.info("GPS", "上报GPS数据", "卫星数", sats_str, "海拔", alt_str)
        end
    end
end)

return {
    -- 供心跳模块查询当前定位状态：true=已定位
    is_fixed = function()
        return gps_fixed
    end,
}
