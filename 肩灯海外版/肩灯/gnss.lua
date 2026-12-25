-- 外部E108-GN03：UART2接收NMEA数据，GPIO16高电平使能供电

local GPS_UART = 2
local GPS_BAUD = 9600
local GPS_PWR_EN = 16
local AGPS_ENABLE = true

local gps_pwr
local gps_enabled = false
local gps_push_timer = nil
local push_gps_report

_G.gps_fixed = false
_G.gps_lat = 0
_G.gps_lng = 0
_G.gps_sats = 0
_G.gps_speed = 0
_G.gps_hight = 0
_G.gps_course = 0
_G.gps_variation = 0
_G.gps_nOrs = "N"
_G.gps_eOrw = "E"

-- 下载AGPS星历，成功返回true，失败返回false。
local function download_agps()
    log.info("AGPS", "开始下载星历数据...")

    while not socket.adapter() do
        log.warn("AGPS", "等待网络连接...")
        local result = sys.waitUntil("IP_READY", 30000)
        if result == false then
            log.warn("AGPS", "等待网络超时")
            return false
        end
    end

    local now = os.time()
    local agps_time = tonumber(io.readFile("/agps_tm") or "0") or 0
    if now - agps_time < 3600 and (io.fileSize("/agps.dat") or 0) > 1024 then
        log.info("AGPS", "星历数据有效，无需更新")
        return true
    end

    local url = "http://download.openluat.com/9501-xingli/HXXT_GPS_BDS_AGNSS_DATA.dat"
    log.info("AGPS", "下载星历: " .. url)
    local code = http.request("GET", url, nil, nil, {dst = "/agps.dat"}).wait()
    if code and code == 200 then
        log.info("AGPS", "星历下载成功")
        io.writeFile("/agps_tm", tostring(now))
        return true
    end

    log.error("AGPS", "星历下载失败: " .. tostring(code))
    return false
end

-- 将已下载的星历分块写入E108-GN03。
local function write_agps_to_gps()
    local agps_data = io.readFile("/agps.dat")
    if not agps_data or #agps_data < 1024 then
        log.warn("AGPS", "星历数据无效")
        return false
    end

    log.info("AGPS", "写入星历数据到GPS模块，长度: " .. #agps_data)
    for offset = 1, #agps_data, 512 do
        if not gps_enabled then
            return false
        end
        uart.write(GPS_UART, agps_data:sub(offset, offset + 511))
        sys.wait(100)
    end
    log.info("AGPS", "星历数据写入完成")
    return true
end

-- 写入参考时间和最近位置，辅助加快定位。
local function write_aid_data()
    if not gps_enabled then
        return
    end

    local date = os.date("!*t")
    if date.year > 2023 then
        local time_str = string.format("$AIDTIME,%d,%d,%d,%d,%d,%d,000",
            date.year, date.month, date.day, date.hour, date.min, date.sec)
        log.info("AGPS", "写入参考时间: " .. time_str)
        uart.write(GPS_UART, time_str .. "\r\n")
        sys.wait(20)
    end

    local loc_str = io.readFile("/last_loc")
    local lat, lng = 31.2304, 121.4737
    if loc_str then
        local jdata = json.decode(loc_str)
        if jdata and jdata.lat then
            lat, lng = jdata.lat, jdata.lng
        end
    end

    local pos_str = string.format("$AIDPOS,%.7f,%s,%.7f,%s,1.0\r\n",
        math.abs(lat), lat >= 0 and "N" or "S",
        math.abs(lng), lng >= 0 and "E" or "W")
    log.info("AGPS", "写入参考位置: " .. pos_str)
    uart.write(GPS_UART, pos_str)
end

-- 解析RMC语句并更新定位状态，首次定位成功后启动周期上报。
local function parse_rmc(data)
    local time, status, lat, lat_dir, lng, lng_dir, speed, course, date, variation, var_dir =
        data:match("%$GNRMC,([%d%.]+),([AV]),([%d%.]*),([NS]?),([%d%.]*),([EW]?),([%d%.]*),([%d%.]*),([%d]*),([%d%.]*),([EW]?)")

    if not status then
        time, status, lat, lat_dir, lng, lng_dir, speed, course, date, variation, var_dir =
            data:match("%$GPRMC,([%d%.]+),([AV]),([%d%.]*),([NS]?),([%d%.]*),([EW]?),([%d%.]*),([%d%.]*),([%d]*),([%d%.]*),([EW]?)")
    end

    if status == "A" and lat and #lat > 0 and lng and #lng > 0 then
        _G.gps_fixed = true
        local lat_deg = math.floor(tonumber(lat) / 100)
        local lat_min = tonumber(lat) % 100
        _G.gps_lat = lat_deg + lat_min / 60
        if lat_dir == "S" then _G.gps_lat = -_G.gps_lat end
        _G.gps_nOrs = (lat_dir == "S") and "S" or "N"

        local lng_deg = math.floor(tonumber(lng) / 100)
        local lng_min = tonumber(lng) % 100
        _G.gps_lng = lng_deg + lng_min / 60
        if lng_dir == "W" then _G.gps_lng = -_G.gps_lng end
        _G.gps_eOrw = (lng_dir == "W") and "W" or "E"

        _G.gps_speed = tonumber(speed) or 0
        _G.gps_course = tonumber(course) or 0
        _G.gps_variation = tonumber(variation) or 0

        local loc_str = string.format('{"lat":%.5f,"lng":%.5f}', _G.gps_lat, _G.gps_lng)
        io.writeFile("/last_loc", loc_str)

        log.info("GPS定位成功", string.format("纬度:%.5f %s, 经度:%.5f %s, 速度:%.2f节",
            _G.gps_lat, _G.gps_nOrs, _G.gps_lng, _G.gps_eOrw, _G.gps_speed))

        if not gps_push_timer and system_cfg.pushTime.gpsTime > 0 then
            log.info("GPS", "首次定位成功，启动" .. system_cfg.pushTime.gpsTime .. "秒定时上报")
            gps_push_timer = sys.timerLoopStart(push_gps_report, system_cfg.pushTime.gpsTime * 1000)
        end
    else
        _G.gps_fixed = false
    end
end

-- 从GGA语句读取参与定位的卫星数和海拔。
local function parse_gga(data)
    local time, lat, lat_dir, lng, lng_dir, quality, sats, hdop, alt =
        data:match("%$G[NP]GGA,([%d%.]*),([%d%.]*),([NS]?),([%d%.]*),([EW]?),(%d*),(%d*),([%d%.]*),([%d%.]*),M")
    if sats and #sats > 0 then
        _G.gps_sats = tonumber(sats) or 0
    end
    if alt and #alt > 0 then
        _G.gps_hight = tonumber(alt) or 0
    end
end

-- 从GSV语句读取可见卫星总数。
local function parse_gsv(data)
    local total_sats = data:match("%$G[NP]GSV,%d+,%d+,(%d+)")
    if total_sats then
        _G.gps_sats = tonumber(total_sats) or _G.gps_sats
    end
end

-- 按OBD-700ECH相同字段格式发布一次GPS数据。
push_gps_report = function()
    if not gps_enabled or not _G.gps_fixed then
        log.debug("pushGps", "GPS未定位或已关闭，跳过上报")
        return
    end

    local gpsDataStr =
        string.format("%.6f", _G.gps_lat) .. "," .. _G.gps_nOrs .. "," ..
        string.format("%.6f", _G.gps_lng) .. "," .. _G.gps_eOrw .. "," ..
        string.format("%.3f", _G.gps_speed) .. "," ..
        string.format("%.2f", _G.gps_variation) .. "," ..
        string.format("%.2f", _G.gps_hight) .. "," ..
        tostring(_G.gps_sats)

    log.info("pushGps", "GPS定位数据", gpsDataStr)
    protocols.pushGpsData(gpsDataStr)
end

-- 初始化GPS供电、UART2、AGPS和NMEA接收回调。
local function init_gps()
    log.info("GPS", "初始化E108-GN03 (UART" .. GPS_UART .. ", " .. GPS_BAUD .. "bps)")
    sys.wait(200)
    if not gps_enabled then
        return
    end

    if not gps_pwr then
        gps_pwr = gpio.setup(GPS_PWR_EN, 1, gpio.PULLUP)
    end
    gps_pwr(1)
    log.info("电源", "定位模块供电已使能 (GPIO" .. GPS_PWR_EN .. "=3.3V)")

    local result = uart.setup(GPS_UART, GPS_BAUD, 8, 1, uart.NONE, uart.LSB, 4096)
    if result ~= 0 then
        gps_enabled = false
        gps_pwr(0)
        log.error("GPS", "UART2初始化失败", result)
        return
    end

    if AGPS_ENABLE then
        sys.taskInit(function()
            if download_agps() and gps_enabled then
                if write_agps_to_gps() then
                    write_aid_data()
                    log.info("GPS", "AGPS辅助定位已启用")
                end
            else
                log.warn("GPS", "AGPS未启用，使用普通定位模式")
            end
        end)
    end

    uart.on(GPS_UART, "receive", function(id, len)
        if not gps_enabled then
            return
        end
        local data = uart.read(id, len)
        if data and #data > 0 then
            for line in data:gmatch("[^\r\n]+") do
                if line:find("%$G") then
                    if line:find("GNRMC") or line:find("GPRMC") then
                        parse_rmc(line)
                    elseif line:find("GNGGA") or line:find("GPGGA") then
                        parse_gga(line)
                    elseif line:find("GNGSV") or line:find("GPGSV") or
                           line:find("BDGSV") or line:find("GBGSV") then
                        parse_gsv(line)
                    end
                end
            end
        end
    end)

    log.info("GPS", "串口监听已启动，等待NMEA数据...")
end

-- 停止GPS上报和串口接收，并通过GPIO16关闭外部模块供电。
local function stop_gps()
    if not gps_enabled then
        return
    end

    gps_enabled = false
    _G.gps_fixed = false
    if gps_push_timer then
        sys.timerStop(gps_push_timer)
        gps_push_timer = nil
    end
    uart.close(GPS_UART)
    if gps_pwr then
        gps_pwr(0)
    end
    log.info("GPS", "串口已关闭，GPIO16供电使能已拉低")
end

sys.subscribe("sys_startGPS", function(state)
    if state == 1 then
        if not gps_enabled then
            gps_enabled = true
            sys.taskInit(init_gps)
        end
    else
        stop_gps()
    end
end)

sys.subscribe("gpspush", function()
    log.info("gpspush", "收到上报间隔变更", system_cfg.pushTime.gpsTime)
    if gps_push_timer then
        sys.timerStop(gps_push_timer)
        gps_push_timer = nil
    end
    if gps_enabled and system_cfg.pushTime.gpsTime > 0 then
        gps_push_timer = sys.timerLoopStart(push_gps_report, system_cfg.pushTime.gpsTime * 1000)
    end
end)

sys.taskInit(function()
    while true do
        sys.wait(1000)
        if gps_enabled then
            log.info("GPS状态", _G.gps_fixed and "已定位" or "未定位")
            log.info("GPS信息", string.format("卫星:%d | 纬度:%.5f | 经度:%.5f | 高度:%.1fm | 速度:%.2f节",
                _G.gps_sats, _G.gps_lat, _G.gps_lng, _G.gps_hight, _G.gps_speed))
        end
    end
end)
