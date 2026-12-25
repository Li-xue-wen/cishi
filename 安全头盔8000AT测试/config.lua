--[[
@module config
@summary 安全头盔项目全局配置模块
@version 2.11
@date 2026.05.10
@description
所有可配置参数的集中管理模块。
修改此文件即可适配不同硬件设备（引脚、MQTT服务器等），
无需改动其他业务逻辑代码。
支持配置持久化到Flash，重启后自动恢复上次设置。
]]

-- ==================== 项目信息配置 ====================
local _M = {}

_M.PROJECT = "HELMET_4G_TEST"
_M.VERSION = "002.011.000"

-- ==================== 配置持久化配置 ====================
--[[
使用fskv模块（Flash键值存储）实现配置持久化
参考: Air8000_fskv_project/fskv_test.lua

关键发现：fskv是全局模块，不需要require，直接使用即可
]]

-- 定义存储键名常量
local KV_GPS_INTERVAL = "gps_int"
local KV_LBS_INTERVAL = "lbs_int"

-- fskv就绪标志
local fskv_ready = false

--[[
功能：初始化fskv模块
返回值：初始化成功返回true
注意：fskv是全局模块，直接使用无需require
]]
function _M.init_fskv()
    if fskv_ready then
        return true
    end

    -- 检查全局fskv是否存在
    if not fskv then
        log.warn("Config", "fskv模块不可用: 全局fskv不存在")
        return false
    end

    -- 检查fskv.init函数是否存在
    if type(fskv.init) ~= "function" then
        log.warn("Config", "fskv模块不可用: fskv.init不存在")
        return false
    end

    -- 初始化fskv
    local ok, err = pcall(fskv.init)
    if ok then
        fskv_ready = true
        log.info("Config", "fskv初始化成功")
        return true
    else
        log.warn("Config", "fskv初始化失败:", err)
        return false
    end
end

--[[
功能：检查fskv是否就绪
]]
local function check_fskv()
    if not fskv or not fskv_ready then
        log.warn("Config", "fskv未就绪，无法操作")
        return false
    end
    return true
end

--[[
功能：保存GPS上报间隔到fskv
]]
local function save_gps_interval(interval)
    if not check_fskv() then
        return false
    end
    local ok, err = pcall(fskv.set, KV_GPS_INTERVAL, interval)
    if ok then
        log.info("Config", "GPS间隔已保存:", interval)
        return true
    else
        log.warn("Config", "保存GPS间隔失败:", err)
        return false
    end
end

--[[
功能：保存LBS上报间隔到fskv
]]
local function save_lbs_interval(interval)
    if not check_fskv() then
        return false
    end
    local ok, err = pcall(fskv.set, KV_LBS_INTERVAL, interval)
    if ok then
        log.info("Config", "LBS间隔已保存:", interval)
        return true
    else
        log.warn("Config", "保存LBS间隔失败:", err)
        return false
    end
end

--[[
功能：从fskv读取GPS上报间隔
]]
local function load_gps_interval()
    if not check_fskv() then
        return nil
    end
    local ok, value = pcall(fskv.get, KV_GPS_INTERVAL)
    if ok and value ~= nil then
        local interval = tonumber(value)
        if interval and interval >= 0 and interval <= 300 then
            log.info("Config", "GPS间隔已读取:", interval)
            return interval
        end
    end
    return nil
end

--[[
功能：从fskv读取LBS上报间隔
]]
local function load_lbs_interval()
    if not check_fskv() then
        return nil
    end
    local ok, value = pcall(fskv.get, KV_LBS_INTERVAL)
    if ok and value ~= nil then
        local interval = tonumber(value)
        if interval and interval >= 0 and interval <= 300 then
            log.info("Config", "LBS间隔已读取:", interval)
            return interval
        end
    end
    return nil
end

--[[
功能：保存当前上报间隔配置
返回值：保存成功返回true，失败返回false
]]
function _M.save_report_config()
    if not fskv_ready then
        log.warn("Config", "fskv未就绪，跳过保存")
        return false
    end
    local gps_ok = save_gps_interval(_M.GPS_REPORT_INTERVAL)
    local lbs_ok = save_lbs_interval(_M.LBS_REPORT_INTERVAL)
    log.info("Config", "上报配置已更新", "GPS:", _M.GPS_REPORT_INTERVAL, "LBS:", _M.LBS_REPORT_INTERVAL)
    return gps_ok and lbs_ok
end

--[[
功能：从Flash加载保存的配置
返回值：加载成功返回true，使用默认值返回false
]]
function _M.load_report_config()
    if not fskv_ready then
        log.warn("Config", "fskv未就绪，使用默认配置")
        log.info("Config", "默认配置", "GPS:", _M.GPS_REPORT_INTERVAL, "LBS:", _M.LBS_REPORT_INTERVAL)
        return false
    end

    local loaded = false

    -- 读取GPS上报间隔
    local gps_interval = load_gps_interval()
    if gps_interval ~= nil then
        _M.GPS_REPORT_INTERVAL = gps_interval
        loaded = true
    end

    -- 读取LBS上报间隔
    local lbs_interval = load_lbs_interval()
    if lbs_interval ~= nil then
        _M.LBS_REPORT_INTERVAL = lbs_interval
        loaded = true
    end

    if loaded then
        log.info("Config", "已从Flash恢复配置", "GPS:", _M.GPS_REPORT_INTERVAL, "LBS:", _M.LBS_REPORT_INTERVAL)
    else
        log.info("Config", "使用默认配置", "GPS:", _M.GPS_REPORT_INTERVAL, "LBS:", _M.LBS_REPORT_INTERVAL)
    end

    return loaded
end

-- ==================== LED控制配置 ====================
_M.LED_PIN = 21
_M.LED_FREQUENCY = 100
_M.LED_DUTY_ON = 100

-- ==================== 按键配置 ====================
_M.KEY_PIN = 0

-- ==================== MQTT服务器配置 ====================
_M.MQTT_HOST = "116.62.161.117"
_M.MQTT_PORT = 1883
_M.MQTT_IS_SSL = false
_M.MQTT_CLIENT_ID = "abc"
_M.MQTT_USERNAME = "9linked"
_M.MQTT_PASSWORD = "9linked!@Ksp"
_M.MQTT_PUB_TOPIC = "SafetyHelmet"
_M.MQTT_SUB_TOPIC = ""

-- ==================== 数据上报间隔配置（单位：秒）====================
_M.GPS_REPORT_INTERVAL = 60
_M.LBS_REPORT_INTERVAL = 60

-- ==================== 上报协议配置 ====================
_M.PROTOCOL_START = "@SAH01"
_M.FRAME_TYPE_GPS = "02"
_M.FRAME_TYPE_LBS = "07"

-- ==================== GPS模块配置 ====================
_M.GPS_GNSS_MODE = 1
_M.GPS_AGPS_ENABLE = true
_M.GPS_DEBUG = false

-- ==================== LBS模块配置 ====================
_M.LBS_INTERVAL = 60000

-- ==================== 状态打印配置 ====================
_M.STATUS_PRINT_DELAY = 3000
_M.STATUS_PRINT_INTERVAL = 5000

-- ==================== 网络等待配置 ====================
_M.MQTT_CONACK_TIMEOUT = 30000
_M.MQTT_MSG_TIMEOUT = 300000
_M.MQTT_RECONNECT_INTERVAL = 10000
_M.LBS_CELL_TIMEOUT = 15000
_M.LBS_REQUEST_TIMEOUT = 10000

-- ==================== 看门狗配置 ====================
_M.WDT_TIMEOUT_MS = 45000
_M.WDT_FEED_INTERVAL_MS = 5000

-- ==================== 配置管理API ====================

function _M.get_project_info()
    return {
        name = _M.PROJECT,
        version = _M.VERSION
    }
end

function _M.get_led_config()
    return {
        pin = _M.LED_PIN,
        frequency = _M.LED_FREQUENCY,
        duty_on = _M.LED_DUTY_ON
    }
end

function _M.get_key_config()
    return {
        pin = _M.KEY_PIN
    }
end

function _M.get_mqtt_config()
    return {
        host = _M.MQTT_HOST,
        port = _M.MQTT_PORT,
        is_ssl = _M.MQTT_IS_SSL,
        client_id = _M.MQTT_CLIENT_ID,
        username = _M.MQTT_USERNAME,
        password = _M.MQTT_PASSWORD,
        pub_topic = _M.MQTT_PUB_TOPIC,
        sub_topic = _M.MQTT_SUB_TOPIC
    }
end

function _M.get_report_intervals()
    return {
        gps = _M.GPS_REPORT_INTERVAL,
        lbs = _M.LBS_REPORT_INTERVAL
    }
end

function _M.set_gps_interval(interval)
    if interval and interval >= 0 and interval <= 300 then
        _M.GPS_REPORT_INTERVAL = interval
        save_gps_interval(interval)
        return true
    end
    return false
end

function _M.set_lbs_interval(interval)
    if interval and interval >= 0 and interval <= 300 then
        _M.LBS_REPORT_INTERVAL = interval
        save_lbs_interval(interval)
        return true
    end
    return false
end

function _M.get_protocol_config()
    return {
        start = _M.PROTOCOL_START,
        frame_type_gps = _M.FRAME_TYPE_GPS,
        frame_type_lbs = _M.FRAME_TYPE_LBS
    }
end

function _M.get_gps_config()
    return {
        gnss_mode = _M.GPS_GNSS_MODE,
        agps_enable = _M.GPS_AGPS_ENABLE,
        debug = _M.GPS_DEBUG
    }
end

function _M.get_lbs_interval()
    return _M.LBS_INTERVAL
end

function _M.get_status_config()
    return {
        print_delay = _M.STATUS_PRINT_DELAY,
        print_interval = _M.STATUS_PRINT_INTERVAL
    }
end

function _M.get_network_config()
    return {
        mqtt_conack_timeout = _M.MQTT_CONACK_TIMEOUT,
        mqtt_msg_timeout = _M.MQTT_MSG_TIMEOUT,
        mqtt_reconnect_interval = _M.MQTT_RECONNECT_INTERVAL,
        lbs_cell_timeout = _M.LBS_CELL_TIMEOUT,
        lbs_request_timeout = _M.LBS_REQUEST_TIMEOUT
    }
end

function _M.get_wdt_config()
    return {
        timeout_ms = _M.WDT_TIMEOUT_MS,
        feed_interval_ms = _M.WDT_FEED_INTERVAL_MS
    }
end

return _M
