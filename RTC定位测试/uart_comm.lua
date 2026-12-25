--[[
@module  uart_comm
@summary UART通信模块 - 最简方式
@version 4.0
@date    2026.08.06
]]

local uart_comm = {}
local config = require("rtc_config")

local uartid = config.uart.id
local uart_baud = config.uart.baudrate

local current_gga = nil
local ggga_update_time = 0
local gps_valid = false

-- NMEA缓冲区
local nmea_buffer = ""

-- 诊断计数器
local cb_count = 0
local total_rx = 0

local function is_gga_sentence(sentence)
    if not sentence then return false end
    -- 用find的plain模式，避免pattern匹配问题
    return sentence:find("$GPGGA,", 1, true) == 1 or sentence:find("$GNGGA,", 1, true) == 1
end

local function parse_gga(sentence)
    if not sentence then return nil end

    local gga_sentence = sentence
    -- GNGGA -> GPGGA 转换
    if sentence:find("$GNGGA,", 1, true) == 1 then
        gga_sentence = "$GPGGA," .. sentence:sub(8)
    end

    -- 去掉开头的$GPGGA,和结尾的*XX校验
    local s = gga_sentence:sub(8)  -- 去掉 "$GPGGA,"
    local star_pos = s:find("*", 1, true)
    if star_pos then
        s = s:sub(1, star_pos - 1)
    end

    -- 按逗号分割字段
    local parts = {}
    local field_idx = 1
    for part in (s .. ","):gmatch("([^,]*),") do
        parts[field_idx] = part
        field_idx = field_idx + 1
    end

    if #parts < 10 then return nil end

    local quality = tonumber(parts[6]) or 0
    local num_sats = tonumber(parts[7]) or 0
    local hdop = tonumber(parts[8]) or 0
    local alt = tonumber(parts[9]) or 0
    local lat_str = parts[2] or ""
    local lat_dir = parts[3] or ""
    local lon_str = parts[4] or ""
    local lon_dir = parts[5] or ""

    local is_valid = true
    if quality == 0 then is_valid = false end
    if lat_str == "" or lon_str == "" then is_valid = false end
    if tonumber(lat_str) == 0 or tonumber(lon_str) == 0 then is_valid = false end

    if not is_valid then
        if gps_valid then
            gps_valid = false
            sys.publish("GPS_INVALID")
        end
        return nil
    end

    local lat = tonumber(lat_str)
    local lon = tonumber(lon_str)
    if lat_dir == "S" then lat = -lat end
    if lon_dir == "W" then lon = -lon end

    local fix_type = "未知"
    if quality == 1 then fix_type = "单点定位(米级)"
    elseif quality == 2 then fix_type = "差分定位(DGPS)"
    elseif quality == 4 then fix_type = "RTK固定解(厘米级)★"
    elseif quality == 5 then fix_type = "RTK浮点解(分米级)"
    end

    local gga_data = {
        sentence = gga_sentence,
        raw = sentence,
        lat = lat, lon = lon,
        quality = quality, fix_type = fix_type,
        num_sats = num_sats, hdop = hdop, alt = alt,
        source = "gps",
        timestamp = mcu.ticks() or 0,
    }

    if not gps_valid then
        gps_valid = true
        log.info("uart_comm", "GPS定位恢复!", fix_type)
        sys.publish("GPS_VALID")
    end

    log.info("uart_comm", string.format("[%s] lat=%.6f lon=%.6f q=%d sats=%d",
        fix_type, lat, lon, quality, num_sats))

    return gga_data
end

-- 处理NMEA缓冲区中的完整行
local function process_nmea_buffer()
    while true do
        local line_end = nmea_buffer:find("\r\n")
        if not line_end then break end

        local line = nmea_buffer:sub(1, line_end - 1)
        nmea_buffer = nmea_buffer:sub(line_end + 2)

        if #line > 0 and line:byte(1) == 0x24 then
            if is_gga_sentence(line) then
                local gga = parse_gga(line)
                if gga then
                    current_gga = gga
                    ggga_update_time = mcu.ticks() or 0
                    sys.publish("GPGGA_READY", gga)
                end
            end
        end
    end
end

-- UART接收回调
local function uart_rx_cb(id, len)
    cb_count = cb_count + 1
    local s = ""
    repeat
        s = uart.read(id, 1024)
        if s and #s > 0 then
            total_rx = total_rx + #s
            nmea_buffer = nmea_buffer .. s
        end
    until not s or #s == 0

    process_nmea_buffer()
end

-- UART初始化
function uart_comm.init()
    log.info("uart_comm", "初始化UART", uartid, uart_baud)

    -- 完全模仿官方simple_uart.lua的初始化方式
    uart.setup(uartid, uart_baud, 8, 1)

    -- 注册接收回调
    uart.on(uartid, "receive", uart_rx_cb)

    log.info("uart_comm", "UART初始化完成")

    -- 诊断任务：每30秒检查一次
    sys.taskInit(function()
        sys.wait(10000)
        while true do
            if cb_count == 0 then
                log.warn("uart_comm", "★ UART从未收到数据! 请检查接线和波特率")
            end
            sys.wait(30000)
        end
    end)
end

-- 发送RTCM数据
function uart_comm.send_rtcm(data)
    if not data or #data == 0 then return false end
    local result = uart.write(uartid, data)
    if result then
        log.info("uart_comm", "RTCM发送成功", #data, "字节")
    else
        log.error("uart_comm", "RTCM发送失败")
    end
    return result
end

function uart_comm.get_gga()
    local now = mcu.ticks() or 0
    if current_gga and (now - ggga_update_time) > 10000 then
        return nil
    end
    return current_gga
end

function uart_comm.is_gps_valid()
    return gps_valid
end

return uart_comm
