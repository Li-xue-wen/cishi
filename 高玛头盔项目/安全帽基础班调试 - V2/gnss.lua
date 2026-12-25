-- ============================================================
-- gnss.lua - 参考 e:\LuatOS-master\测试\main.lua 样式重写
-- 方式：直接 uart.setup() + uart.on("receive") 自行解析 NMEA
-- 不依赖 exgnss/libgnss 封装库，逻辑完全等价于 测试/main.lua
-- ============================================================

-- 加载 exgnss 兼容层到全局（flashled.lua/protocols.lua 直接用全局 exgnss.is_fix()）
exgnss = require("exgnss")

-- ==================== 硬件配置（与 测试/main.lua 一致） ====================
local GPS_UART = 2
local GPS_BAUD = 9600
local AGPS_ENABLE = true
local GPS_PWR_EN = 22  -- GPIO22 GPS电源使能，对应 app.lua 中的 gps_en

-- ==================== 全局状态（供 exgnss 兼容层和其他模块使用） ====================
_G.gps_fixed = false
_G.gps_lat   = 0
_G.gps_lng   = 0
_G.gps_sats  = 0
_G.gps_speed = 0
_G.gps_hight = 0
_G.gps_course= 0
_G.gps_variation = 0
_G.gps_nOrs  = "N"
_G.gps_eOrw  = "E"
_G.gps_last_rmc = {}   -- 最近一条原始RMC，兼容 exgnss.rmc()

-- 上报定时器句柄
local gps_push_timer = nil

-- ==================== LED闪烁（复用 测试/main.lua 逻辑） ====================
local function blink_led(pin, count, duration)
    if count <= 0 then return end
    local led = gpio.setup(pin, 0, gpio.PULLUP)
    local blink_state = 0
    local blink_count = count * 2
    local t
    t = sys.timerLoopStart(function()
        blink_state = blink_state + 1
        if blink_state <= blink_count then
            led(blink_state % 2)
        else
            sys.timerStop(t)
            led(1)
        end
    end, duration)
end

-- ==================== AGPS：下载星历数据（与 测试/main.lua 一致） ====================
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
    -- 北斗1h / GPS4h，和旧版 exgnss 有效期保持一致
    if now - agps_time < 3600 and io.fileSize("/agps.dat") > 1024 then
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
    else
        log.error("AGPS", "星历下载失败: " .. tostring(code))
        return false
    end
end

-- ==================== AGPS：写入星历到 GPS 模块（与 测试/main.lua 一致） ====================
local function write_agps_to_gps()
    local agps_data = io.readFile("/agps.dat")
    if not agps_data or #agps_data < 1024 then
        log.warn("AGPS", "星历数据无效")
        return false
    end

    log.info("AGPS", "写入星历数据到GPS模块，长度: " .. #agps_data)
    for offset = 1, #agps_data, 512 do
        local chunk = agps_data:sub(offset, offset + 511)
        uart.write(GPS_UART, chunk)
        sys.wait(100)
    end
    log.info("AGPS", "星历数据写入完成")
    return true
end

-- ==================== AGPS：写入参考时间 + 参考位置（与 测试/main.lua 一致） ====================
local function write_aid_data()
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
        math.abs(lat), lat >= 0 and 'N' or 'S',
        math.abs(lng), lng >= 0 and 'E' or 'W')
    log.info("AGPS", "写入参考位置: " .. pos_str)
    uart.write(GPS_UART, pos_str)
end

-- ==================== 解析 NMEA RMC（与 测试/main.lua 一致） ====================
local function parse_rmc(data)
    -- 兼容 $GNRMC 和 $GPRMC
    local time, status, lat, lat_dir, lng, lng_dir, speed, course, date, variation, var_dir =
        data:match("%$GNRMC,([%d%.]+),([AV]),([%d%.]*),([NS]?),([%d%.]*),([EW]?),([%d%.]*),([%d%.]*),([%d]*),([%d%.]*),([EW]?)")

    if not status then
        time, status, lat, lat_dir, lng, lng_dir, speed, course, date, variation, var_dir =
            data:match("%$GPRMC,([%d%.]+),([AV]),([%d%.]*),([NS]?),([%d%.]*),([EW]?),([%d%.]*),([%d%.]*),([%d]*),([%d%.]*),([EW]?)")
    end

    -- 保存原始RMC table（供 exgnss.rmc() 兼容层）
    _G.gps_last_rmc = {
        time = time,
        valid = status == "A",
        lat_raw = lat,
        lat_dir = lat_dir,
        lng_raw = lng,
        lng_dir = lng_dir,
        speed_raw = speed,
        course_raw = course,
        date = date,
        variation_raw = variation,
        var_dir = var_dir
    }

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

        -- 保存最近定位位置，用于下次AGPS参考
        local loc_str = string.format('{"lat":%.5f,"lng":%.5f}', _G.gps_lat, _G.gps_lng)
        io.writeFile("/last_loc", loc_str)

        log.info("GPS定位成功", string.format("纬度:%.5f %s, 经度:%.5f %s, 速度:%.2f节",
            _G.gps_lat, _G.gps_nOrs, _G.gps_lng, _G.gps_eOrw, _G.gps_speed))

        -- 首次定位成功后启动定时上报
        if not gps_push_timer and system_cfg and system_cfg.pushTime and system_cfg.pushTime.gpsTime and system_cfg.pushTime.gpsTime > 0 then
            log.info("GPS", "首次定位成功，启动" .. system_cfg.pushTime.gpsTime .. "秒定时上报")
            gps_push_timer = sys.timerLoopStart(push_gps_report, system_cfg.pushTime.gpsTime * 1000)
        end
    else
        _G.gps_fixed = false
    end
end

-- ==================== 解析 NMEA GGA（补充高度信息，旧版需要 hight 上报） ====================
local function parse_gga(data)
    -- $GNGGA or $GPGGA
    -- 格式：$GxGGA,time,lat,NS,lng,EW,quality,sat_num,HDOP,altitude,M,...
    local time, lat, lat_dir, lng, lng_dir, quality, sats, hdop, alt =
        data:match("%$G[NP]GGA,([%d%.]*),([%d%.]*),([NS]?),([%d%.]*),([EW]?),(%d*),(%d*),([%d%.]*),([%d%.]*),M")
    if sats and #sats > 0 then
        _G.gps_sats = tonumber(sats) or 0
    end
    if alt and #alt > 0 then
        _G.gps_hight = tonumber(alt) or 0
    end
end

-- ==================== 解析 NMEA GSV（卫星总数，与 测试/main.lua 一致） ====================
local function parse_gsv(data)
    -- $GxGSV,total_msgs,msg_num,total_sats,...
    local total_sats = data:match("%$G[NP]GSV,%d+,%d+,(%d+)")
    if total_sats then
        _G.gps_sats = tonumber(total_sats) or _G.gps_sats
    end
end

-- ==================== GPS 定时上报函数（与旧版数据格式兼容） ====================
function push_gps_report()
    if not _G.gps_fixed then
        log.debug("pushGps", "GPS未定位，跳过上报")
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
    if protocols and protocols.pushGpsData then
        protocols.pushGpsData(gpsDataStr)
    end
end

-- ==================== 初始化 GPS 模块（与 测试/main.lua 完全等价） ====================
local function init_gps()
    log.info("GPS", "初始化外部GPS模块 (UART" .. GPS_UART .. ", " .. GPS_BAUD .. "bps)")
    sys.wait(200)

    -- 确保GPS电源使能（GPIO22=1），与旧版 gps_en(1) 一致
    local gps_pwr = gpio.setup(GPS_PWR_EN, 1, gpio.PULLUP)
    gps_pwr(1)
    log.info("电源", "定位模块供电已使能 (GPIO" .. GPS_PWR_EN .. "=3.3V)")

    -- 串口初始化
    uart.setup(GPS_UART, GPS_BAUD, 8, 1, uart.NONE, uart.LSB, 4096)

    -- AGPS 辅助定位
    if AGPS_ENABLE then
        log.info("GPS", "启用AGPS快速定位")
        sys.taskInit(function()
            if download_agps() then
                write_agps_to_gps()
                write_aid_data()
                log.info("GPS", "AGPS辅助定位已启用，定位速度将大幅提升")
                -- 绿灯闪3次 = AGPS就绪
                blink_led(7, 3, 200)
            else
                log.warn("GPS", "AGPS下载失败，使用普通定位模式")
            end
        end)
    end

    -- ==================== 串口 receive 事件（NMEA解析 + 只保留精简日志） ====================
    uart.on(GPS_UART, "receive", function(id, len)
        local data = uart.read(id, len)
        if data and #data > 0 then
            -- GPS原始NMEA数据日志已关闭（用户要求只保留"GPS定位成功"和"GPS信息"两条）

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

-- ==================== gpspush 订阅：支持远程动态修改 GPS 上报间隔 ====================
sys.subscribe("gpspush", function()
    log.info("gpspush", "收到上报间隔变更，新值:", tostring(system_cfg and system_cfg.pushTime and system_cfg.pushTime.gpsTime or "nil"))
    if gps_push_timer then
        sys.timerStop(gps_push_timer)
        gps_push_timer = nil
    end
    local interval = (system_cfg and system_cfg.pushTime and system_cfg.pushTime.gpsTime) or 0
    if interval > 0 then
        log.debug("gpspush", "启动上报定时器，间隔:", interval, "秒")
        gps_push_timer = sys.timerLoopStart(push_gps_report, interval * 1000)
    else
        log.debug("gpspush", "上报间隔为0，不启动定时上报")
    end
end)

-- ==================== 每秒打印一次 GPS 状态（参考 测试/main.lua L344-L352） ====================
sys.taskInit(function()
    while true do
        sys.wait(1000)
        log.info("GPS状态", _G.gps_fixed and "已定位" or "未定位")
        log.info("GPS信息", string.format("卫星:%d | 纬度:%.5f | 经度:%.5f | 高度:%.1fm | 速度:%.2f节",
            _G.gps_sats, _G.gps_lat, _G.gps_lng, _G.gps_hight, _G.gps_speed))
    end
end)

-- ==================== 启动初始化 ====================
sys.taskInit(init_gps)
