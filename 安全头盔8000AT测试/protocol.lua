--[[
@module protocol
@summary 数据协议封装模块
@version 2.4
@date 2026.05.09
@description
负责数据帧的封装与解析，与业务逻辑解耦。
支持：
- GPS数据帧封装
- LBS数据帧封装
- 服务器指令解析
协议格式：@SAH01,<IMEI>,<帧类型>,<数据内容>,<CRC32校验>*
]]

-- 引入工具模块（依赖utils.lua）
local utils = require("utils")
-- 引入配置模块（依赖config.lua）
local config = require("config")

local _M = {}

--[[
功能：构建GPS数据帧
参数：
  imei: 设备IMEI号
  gps_data: GPS数据表，包含以下字段：
    - lat: 纬度（度格式）
    - lng: 经度（度格式）
    - speed: 速度（km/h）
    - course: 航向角（度）
返回值：完整的协议帧字符串
数据帧格式：
  @SAH01,861234567890123,02,3107.4074,N,12107.4074,E,12.3,45.6,ABCDEF01*
  @SAH01,123451234512345,02,1130.1234,N,1130.1234,E,100.1,123.4,d5236955*
  |协议头|    IMEI    |类型|   纬度   |半球|   经度    |半球|速度|航向| CRC   |
]]
function _M.pack_gps_frame(imei, gps_data)
    local cfg = config.get_protocol_config()
    local imei_str = utils.format_imei(imei)

    -- 转换纬度为度分格式
    local lat_str = utils.deg_to_dm(gps_data.lat, false)
    local lat_hemisphere = utils.get_lat_hemisphere(gps_data.lat)

    -- 转换经度为度分格式
    local lng_str = utils.deg_to_dm(gps_data.lng, true)
    local lng_hemisphere = utils.get_lng_hemisphere(gps_data.lng)

    -- 格式化速度和航向
    local speed_str = utils.format_speed(gps_data.speed)
    local course_str = utils.format_course(gps_data.course)

    -- 构造数据部分（不含协议头和CRC）
    local data_part = string.format("%s,%s,%s,%s,%s,%s",
        lat_str, lat_hemisphere,
        lng_str, lng_hemisphere,
        speed_str, course_str)

    -- 计算CRC校验（包含IMEI、帧类型、数据部分）
    local crc_data = string.format("%s,%s,%s",
        imei_str, cfg.frame_type_gps, data_part)
    local crc = utils.crc32(crc_data)

    -- 组合完整协议帧（注意：cfg.start 而不是 cfg.protocol_start）
    local frame = string.format("%s,%s,%s,%s,%s*",
        cfg.start, imei_str, cfg.frame_type_gps, data_part, crc)

    return frame
end

--[[
功能：构建LBS基站定位数据帧
参数：
  imei: 设备IMEI号
  lbs_data: LBS数据表，包含以下字段：
    - lat: 纬度（度格式）
    - lng: 经度（度格式）
返回值：完整的协议帧字符串
数据帧格式：
  @SAH01,861234567890123,07,31.1234567,121.1234567,ABCDEF01*
  |协议头|    IMEI    |类型|   纬度     |   经度     | CRC   |
注意：LBS数据采用7位小数度格式，与GPS的度分格式不同
]]
function _M.pack_lbs_frame(imei, lbs_data)
    local cfg = config.get_protocol_config()
    local imei_str = utils.format_imei(imei)

    -- 格式化LBS经纬度（7位小数）
    local lat_str = string.format("%.7f", lbs_data.lat or 0)
    local lng_str = string.format("%.7f", lbs_data.lng or 0)

    -- 构造数据部分
    local data_part = string.format("%s,%s", lat_str, lng_str)

    -- 计算CRC校验
    local crc_data = string.format("%s,%s,%s",
        imei_str, cfg.frame_type_lbs, data_part)
    local crc = utils.crc32(crc_data)

    -- 组合完整协议帧（注意：cfg.start 而不是 cfg.protocol_start）
    local frame = string.format("%s,%s,%s,%s,%s*",
        cfg.start, imei_str, cfg.frame_type_lbs, data_part, crc)

    return frame
end

--[[
功能：解析MQTT下发的服务器指令
参数：
  payload: MQTT收到的消息 payload
返回值：解析结果表，包含以下字段：
    - success: 是否解析成功
    - type: 指令类型（"gps_interval" / "lbs_interval"）
    - value: 解析到的数值（仅解析成功时有意义）
说明：
  支持的命令格式：
    AT+GPSTIMESET=<秒数>#   - 设置GPS上报间隔
    AT+LBSTIMESET=<秒数>#   - 设置LBS上报间隔
示例：
  local result = protocol.parse_command("AT+GPSTIMESET=30#")
  -- result = { success = true, type = "gps_interval", value = 30 }
]]
function _M.parse_command(payload)
    local result = {
        success = false,
        type = nil,
        value = nil
    }

    -- 参数检查
    if not payload or type(payload) ~= "string" then
        return result
    end

    -- 解析GPS间隔设置指令：AT+GPSTIMESET=<秒数>#
    local gps_cmd = payload:match("AT%+GPSTIMESET=(%d+)")
    if gps_cmd then
        local interval = tonumber(gps_cmd)
        if interval and interval >= 0 and interval <= 300 then
            result.success = true
            result.type = "gps_interval"
            result.value = interval
            return result
        end
    end

    -- 解析LBS间隔设置指令：AT+LBSTIMESET=<秒数>#
    local lbs_cmd = payload:match("AT%+LBSTIMESET=(%d+)")
    if lbs_cmd then
        local interval = tonumber(lbs_cmd)
        if interval and interval >= 0 and interval <= 300 then
            result.success = true
            result.type = "lbs_interval"
            result.value = interval
            return result
        end
    end

    return result
end

--[[
功能：获取协议帧类型的显示名称
参数：
  frame_type: 帧类型字符串（如 "02", "07"）
返回值：可读的类型名称
]]
function _M.get_frame_type_name(frame_type)
    local names = {
        ["02"] = "GPS定位数据",
        ["07"] = "LBS基站定位"
    }
    return names[frame_type] or "未知类型"
end

return _M
