--[[
@module  lbs_loc
@summary LBS基站定位模块 - 使用合宙免费lbsLoc2单基站定位
@version 1.0
@date    2026.08.05
@author  用户
@usage
本文件使用合宙免费的lbsLoc2单基站定位服务作为GPS定位的备选方案。
当RT-625N未定位时，使用基站定位获取大致位置，构建GPGGA语句发送给千寻服务器。

对外接口：
lbs_loc.init()              -- 初始化LBS定位
lbs_loc.request()           -- 请求一次基站定位
lbs_loc.is_valid()          -- 获取LBS定位状态
lbs_loc.get_gga()           -- 获取LBS构建的GPGGA数据
]]

local lbs_loc = {}
local config = require("rtc_config")

local lbsLoc2 = require("lbsLoc2")

-- LBS定位结果
local lbs_lat = nil
local lbs_lon = nil
local lbs_valid = false
local lbs_update_time = 0
-- LBS定位任务是否在运行
local lbs_running = false

----------------------------------------------------------------------
-- 将十进制度数转换为NMEA GGA格式
-- 例如: 30.314960 -> 3018.897600 (ddmm.mmmm格式)
----------------------------------------------------------------------
local function dec_to_nmea_lat(lat)
    lat = tonumber(lat)
    local abs_lat = math.abs(lat)
    local deg = math.floor(abs_lat)
    local min = (abs_lat - deg) * 60
    return string.format("%02d%.4f", deg, min), (lat >= 0) and "N" or "S"
end

local function dec_to_nmea_lon(lon)
    lon = tonumber(lon)
    local abs_lon = math.abs(lon)
    local deg = math.floor(abs_lon)
    local min = (abs_lon - deg) * 60
    return string.format("%03d%.4f", deg, min), (lon >= 0) and "E" or "W"
end

----------------------------------------------------------------------
-- 根据LBS定位结果构建GPGGA语句
----------------------------------------------------------------------
local function build_gga_from_lbs(lat, lon)
    local lat_str, lat_dir = dec_to_nmea_lat(lat)
    local lon_str, lon_dir = dec_to_nmea_lon(lon)

    -- 构建GPGGA语句
    -- $GPGGA,time,lat,N,lon,E,quality,sats,hdop,alt,M,sep,M,age,station*cs
    -- LBS定位quality=1(单点定位), sats=0, hdop=99.0(精度差)
    local gga_body = string.format("GPGGA,000000.000,%s,%s,%s,%s,1,00,99.0,0.0,M,0.0,M,,",
        lat_str, lat_dir, lon_str, lon_dir)

    -- 计算校验和（XOR）
    local checksum = 0
    for i = 1, #gga_body do
        checksum = checksum ~ string.byte(gga_body, i)
    end

    local gga_sentence = "$" .. gga_body .. "*" .. string.format("%02X", checksum)

    local gga_data = {
        sentence = gga_sentence,
        lat = lat,
        lon = lon,
        quality = 1,
        num_sats = 0,
        hdop = 99.0,
        alt = 0,
        source = "lbs",  -- 数据来源：LBS基站定位
        timestamp = mcu.ticks() or 0,
    }

    return gga_data
end

----------------------------------------------------------------------
-- LBS定位任务
----------------------------------------------------------------------
local function lbs_task_func()
    lbs_running = true

    -- 等待网络就绪
    while not socket.adapter(socket.dft()) do
        log.warn("lbs_loc", "等待4G网络就绪...")
        sys.waitUntil("IP_READY", 1000)
    end

    log.info("lbs_loc", "4G网络已就绪，启动LBS定位")

    while lbs_running do
        -- 扫描基站信息
        mobile.reqCellInfo(15)
        sys.waitUntil("CELL_INFO_UPDATE", 3000)

        -- 请求单基站定位
        local lat, lng = lbsLoc2.request(5000)

        if lat and lng and lat ~= 0 and lng ~= 0 then
            lbs_lat = lat
            lbs_lon = lng
            lbs_valid = true
            lbs_update_time = mcu.ticks() or 0
            log.info("lbs_loc", "LBS定位成功", string.format("lat=%.6f lon=%.6f", lat, lng))

            -- 发布LBS定位成功事件
            sys.publish("LBS_VALID")
        else
            if lbs_valid then
                lbs_valid = false
                log.warn("lbs_loc", "LBS定位失败")
                sys.publish("LBS_INVALID")
            end
        end

        -- 按配置间隔循环
        sys.wait(config.lbs.interval)
    end
end

----------------------------------------------------------------------
-- 对外接口
----------------------------------------------------------------------

-- 初始化LBS定位
function lbs_loc.init()
    log.info("lbs_loc", "初始化LBS基站定位模块")
    sys.taskInit(lbs_task_func)
end

-- 获取LBS定位状态
function lbs_loc.is_valid()
    -- 如果数据超过5分钟未更新，认为已过期
    local now = mcu.ticks() or 0
    if lbs_valid and (now - lbs_update_time) > 300000 then
        log.warn("lbs_loc", "LBS数据已过期")
        return false
    end
    return lbs_valid
end

-- 获取LBS构建的GPGGA数据
function lbs_loc.get_gga()
    if not lbs_valid or not lbs_lat or not lbs_lon then
        return nil
    end
    return build_gga_from_lbs(lbs_lat, lbs_lon)
end

return lbs_loc
