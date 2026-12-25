-- gnss_ext.lua - 外部GNSS模块适配（EWM108-GN06B）
-- 绕过exgnss库，直接通过串口读取NMEA数据

local gnss_ext = {}

local gps_uart = 2
local gps_baud = 9600
local gps_fixed = false
local gps_lat = 0
local gps_lng = 0
local gps_speed = 0
local gps_sats = 0

-- 解析NMEA RMC语句
local function parse_rmc(data)
    -- $GNRMC,123519,A,4807.038,N,00114.323,W,000.0,070.0,091207,,,A*50
    local time, status, lat, lat_dir, lng, lng_dir, speed, course, date, mv, mv_dir, mode = 
        data:match("%$GNRMC,([%d%.]+),([AV]),([%d%.]+),([NS]),([%d%.]+),([EW]),([%d%.]*),?([%d%.]*),?([%d]*),?([%d%.]*),?([EW]?),?([ADE]?)%*")
    
    if not status then
        time, status, lat, lat_dir, lng, lng_dir, speed, course, date, mv, mv_dir, mode = 
            data:match("%$GPRMC,([%d%.]+),([AV]),([%d%.]+),([NS]),([%d%.]+),([EW]),([%d%.]*),?([%d%.]*),?([%d]*),?([%d%.]*),?([EW]?),?([ADE]?)%*")
    end
    
    if status == "A" then
        gps_fixed = true
        local lat_deg = math.floor(tonumber(lat) / 100)
        local lat_min = tonumber(lat) % 100
        gps_lat = lat_deg + lat_min / 60
        if lat_dir == "S" then gps_lat = -gps_lat end
        
        local lng_deg = math.floor(tonumber(lng) / 100)
        local lng_min = tonumber(lng) % 100
        gps_lng = lng_deg + lng_min / 60
        if lng_dir == "W" then gps_lng = -gps_lng end
        
        gps_speed = tonumber(speed) or 0
        
        log.info("GPS定位成功", string.format("纬度:%.5f, 经度:%.5f, 速度:%.2f", gps_lat, gps_lng, gps_speed))
        
        if protocols then
            local gpsDataStr = string.format("%.5f,N,%.5f,E,%.2f,0,0,%d", gps_lat, gps_lng, gps_speed, gps_sats)
            protocols.pushGpsData(gpsDataStr)
        end
    else
        gps_fixed = false
        log.debug("GPS未定位", "等待卫星信号...")
    end
end

-- 解析NMEA GSV语句
local function parse_gsv(data)
    local total_msgs, msg_num, total_sats = data:match("%$G[NP]GSV,(%d+),(%d+),(%d+)")
    if total_sats then
        gps_sats = tonumber(total_sats)
        log.debug("可见卫星数", gps_sats)
    end
end

-- 解析NMEA GGA语句
local function parse_gga(data)
    local time, lat, lat_dir, lng, lng_dir, fix_quality, num_sats, hdop, altitude = 
        data:match("%$G[NP]GGA,([%d%.]+),([%d%.]+),([NS]),([%d%.]+),([EW]),(%d),(%d+),([%d%.]+),([%-%d%.]+)")
    
    if num_sats then
        gps_sats = tonumber(num_sats)
    end
end

-- 处理接收到的NMEA数据
local function process_nmea(data)
    if data:find("$GNRMC") or data:find("$GPRMC") then
        parse_rmc(data)
    elseif data:find("$GNGSV") or data:find("$GPGSV") then
        parse_gsv(data)
    elseif data:find("$GNGGA") or data:find("$GPGGA") then
        parse_gga(data)
    end
end

-- 初始化外部GPS模块
local function init_ext_gps()
    log.info("init_ext_gps", "初始化外部GPS模块")
    
    uart.setup(gps_uart, gps_baud, 8, 1, uart.NONE, uart.LSB, 1024)
    
    uart.on(gps_uart, "receive", function(id, len)
        local data = uart.read(id, len)
        if data and #data > 0 then
            log.debug("GPS原始数据", data)
            
            for line in data:gmatch("[^\r\n]+") do
                if line:find("%$G") then
                    process_nmea(line)
                end
            end
        end
    end)
    
    log.info("init_ext_gps", "串口监听已启动，波特率:" .. gps_baud)
end

-- 获取GPS状态
gnss_ext.is_fix = function()
    return gps_fixed
end

gnss_ext.get_lat = function()
    return gps_lat
end

gnss_ext.get_lng = function()
    return gps_lng
end

gnss_ext.get_speed = function()
    return gps_speed
end

gnss_ext.get_sats = function()
    return gps_sats
end

-- 启动GPS任务
sys.taskInit(function()
    sys.wait(3000)
    init_ext_gps()
end)

-- 每秒打印一次GPS状态
sys.taskInit(function()
    while 1 do
        sys.wait(1000)
        log.info("GPS状态", gps_fixed and "已定位" or "未定位")
        log.info("GPS信息", string.format("卫星:%d, 纬度:%.5f, 经度:%.5f", gps_sats, gps_lat, gps_lng))
    end
end)

return gnss_ext
