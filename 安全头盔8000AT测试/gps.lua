--[[
@module gps
@summary GPS定位模块
@version 2.4
@date 2026.05.09
@description
GPS模块初始化和数据采集。
提供：
- GPS模块初始化
- 定位状态查询
- 定位数据获取
依赖exgnss模块实现GPS定位功能
]]

-- 引入配置模块
local config = require("config")
-- 引入网络模块（用于检查网络状态）
local network = require("network")

-- 尝试引入GPS定位模块（兼容不同模组）
local exgnss = nil
local ok, err = pcall(require, "exgnss")
if ok then
    exgnss = err
    log.info("GPS", "使用exgnss模块")
else
    -- 尝试使用libgnss作为备选
    local gnss_ok, gnss_err = pcall(require, "gnss")
    if gnss_ok then
        exgnss = gnss_err
        log.info("GPS", "使用gnss模块")
    else
        log.warn("GPS", "exgnss和gnss模块都不可用，GPS功能将受限")
    end
end

local _M = {}

-- GPS状态变量（模块内部使用）
local gps_fixed = false
local gps_lat = nil
local gps_lng = nil
local gps_alt = nil
local gps_speed = nil
local gps_course = nil
local gps_satellites = nil

--[[
功能：检查GPS是否已定位
返回值：true表示已定位，false表示未定位
]]
function _M.is_fixed()
    return gps_fixed
end

--[[
功能：获取GPS定位数据
返回值：数据表，包含以下字段：
  - lat: 纬度（度格式）
  - lng: 经度（度格式）
  - alt: 海拔（米）
  - speed: 速度（km/h）
  - course: 航向角（度）
  - satellites: 可见卫星数
注意：GPS未定位时返回nil
]]
function _M.get_data()
    if not gps_fixed then
        return nil
    end
    return {
        lat = gps_lat,
        lng = gps_lng,
        alt = gps_alt,
        speed = gps_speed,
        course = gps_course,
        satellites = gps_satellites
    }
end

--[[
功能：获取经纬度（简写版本）
返回值：纬度, 经度（未定位时返回nil, nil）
]]
function _M.get_position()
    return gps_lat, gps_lng
end

--[[
功能：获取当前上报间隔
返回值：间隔秒数
]]
function _M.get_report_interval()
    local intervals = config.get_report_intervals()
    return intervals.gps
end

--[[
功能：GPS状态变化事件处理（系统回调）
触发时机：GPS模块定位成功或丢失定位时
event参数：
  - "FIXED": 定位成功
  - "LOSE": 定位丢失
处理逻辑：
  1. 定位成功时，从RMC语句获取经纬度、速度、航向
  2. 从GGA语句获取海拔、卫星数
  3. 定位丢失时，清除GPS状态变量
]]
local function on_gnss_state(event, ticks)
    log.info("GPS", "状态变化", event)
    if event == "FIXED" then
        gps_fixed = true
        -- RMC语句：推荐定位信息（包含经纬度、速度、日期时间）
        local rmc = exgnss.rmc(0)
        if rmc then
            gps_lat = rmc.lat
            gps_lng = rmc.lng
            gps_speed = rmc.speed
            gps_course = rmc.course
        end
        -- GGA语句：全球定位系统定位数据（包含海拔、卫星数）
        local gga = exgnss.gga(0)
        if gga then
            gps_alt = gga.alt
            gps_satellites = gga.sats
        end
        log.info("GPS", "定位成功",
            "纬度", gps_lat and string.format("%.6f", gps_lat) or "无",
            "经度", gps_lng and string.format("%.6f", gps_lng) or "无")
    elseif event == "LOSE" then
        gps_fixed = false
        log.warn("GPS", "定位丢失")
    end
end

--[[
功能：GPS模块初始化
说明：
  1. 等待4G网络就绪（AGPS需要网络）
  2. 配置GPS模式（GPS+北斗混合）
  3. 启用AGPS（加速首次定位）
  4. 打开GPS模块
调用时机：系统启动后，网络就绪时调用
]]
function _M.init()
    -- 订阅GPS状态事件
    sys.subscribe("GNSS_STATE", on_gnss_state)

    -- 启动GPS初始化任务
    sys.taskInit(function()
        -- 等待网络就绪
        while not network.is_net_connected() do
            sys.wait(1000)
        end
        log.info("GPS", "========== GPS初始化开始 ==========")

        -- 检查exgnss模块是否可用
        if not exgnss then
            log.error("GPS", "exgnss模块不可用，无法启动GPS")
            return
        end

        -- 获取GPS配置
        local gps_cfg = config.get_gps_config()

        -- 配置GPS参数
        local gnss_opts = {
            gnssmode = gps_cfg.gnss_mode,    -- GPS+北斗混合模式
            agps_enable = gps_cfg.agps_enable,  -- 启用AGPS
            debug = gps_cfg.debug
        }
        exgnss.setup(gnss_opts)

        -- 打开GPS模块
        exgnss.open(exgnss.DEFAULT, {tag = "helmet_gps"})
        log.info("GPS", "GPS已启动，等待定位...")
    end)
end

return _M
