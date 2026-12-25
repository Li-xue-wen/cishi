--[[
@module utils
@summary LuatOS通用工具函数模块
@version 2.4
@date 2026.05.09
@description
通用工具函数集合，不依赖任何业务逻辑模块。
提供：
- 字符串处理
- 格式转换
- 数学计算
等基础功能
]]

local _M = {}

--[[
功能：计算字符串的CRC32校验码
参数：
  data: 需要计算校验的字符串
返回值：8位十六进制格式的CRC32字符串
用途：接收方通过重新计算CRC32并与发送的CRC32对比，验证数据是否损坏
示例：
  local crc = utils.crc32("861234567890123,02,3107.4074,N,12107.4074,E")
  -- 返回 "ABCDEF01" 格式的校验码
]]
function _M.crc32(data)
    local crc = crypto.crc32(data)
    return string.format("%08x", crc)
end

--[[
功能：将十进制度格式（DD）转换为度分格式（DDM）
参数：
  deg: 十进制度格式的经度或纬度值
    - 纬度范围：-90 ~ 90
    - 经度范围：-180 ~ 180
  is_lng: 是否为经度（经度需要3位整数部分，纬度需要2位）
返回值：度分格式字符串
算法：
  1. 取绝对值
  2. 整数部分为"度"
  3. 小数部分 * 60 = "分"
示例：
  deg_to_dm(31.123456, false) -> "3107.4074"（纬度，2位整数）
  deg_to_dm(121.123456, true) -> "12107.4074"（经度，3位整数）
]]
function _M.deg_to_dm(deg, is_lng)
    -- 无效值或零值返回默认零字符串
    if not deg or deg == 0 then
        return is_lng and "00000.0000" or "0000.0000"
    end
    local abs_deg = math.abs(deg)
    local d = math.floor(abs_deg)           -- 取整数部分（度）
    local m = (abs_deg - d) * 60            -- 剩余部分转换为分
    if is_lng then
        -- 经度：3位整数 + 7位小数（含小数点共8位）
        return string.format("%03d%07.4f", d, m)
    else
        -- 纬度：2位整数 + 7位小数（含小数点共8位）
        return string.format("%02d%07.4f", d, m)
    end
end

--[[
功能：将速度从km/h转换为节（海里/小时）
参数：
  speed_kmh: 速度，单位km/h
返回值：速度，单位节（knots）
换算公式：1节 = 1.852 km/h
         所以 km/h 转 节 = km/h / 1.852 * 1.94384（简化后）
说明：航空和航海领域常用节作为速度单位
]]
function _M.kmh_to_knots(speed_kmh)
    return (speed_kmh or 0) * 1.94384
end

--[[
功能：限制数值在指定范围内
参数：
  value: 要限制的数值
  min: 最小值
  max: 最大值
返回值：限制后的数值
说明：常用于传感器数据校准、用户输入限制等
]]
function _M.clamp(value, min, max)
    if value < min then return min end
    if value > max then return max end
    return value
end

--[[
功能：格式化速度值为协议要求的字符串
参数：
  speed: 速度，单位km/h
返回值：格式化后的速度字符串，单位节，保留1位小数
说明：协议要求速度范围0~999.9节
]]
function _M.format_speed(speed)
    local knots = _M.kmh_to_knots(speed)
    knots = _M.clamp(knots, 0, 999.9)
    return string.format("%.1f", knots)
end

--[[
功能：格式化航向值为协议要求的字符串
参数：
  course: 航向角，单位度（0~360）
返回值：格式化后的航向字符串，保留1位小数
说明：协议要求航向范围0~359.9度
]]
function _M.format_course(course)
    local c = _M.clamp(course or 0, 0, 359.9)
    return string.format("%.1f", c)
end

--[[
功能：判断纬度所在半球
参数：
  lat: 纬度值
返回值："N"表示北半球，"S"表示南半球
说明：赤道以北为北半球（N），赤道以南为南半球（S）
]]
function _M.get_lat_hemisphere(lat)
    return (lat or 0) >= 0 and "N" or "S"
end

--[[
功能：判断经度所在半球
参数：
  lng: 经度值
返回值："E"表示东半球，"W"表示西半球
说明：本初子午线以东为东半球（E），以西为西半球（W）
]]
function _M.get_lng_hemisphere(lng)
    return (lng or 0) >= 0 and "E" or "W"
end

--[[
功能：安全获取字符串值，避免nil错误
参数：
  value: 要检查的值
  default: 默认值（当value为nil或空时返回）
返回值：原值或默认值
]]
function _M.safe_string(value, default)
    if value == nil or value == "" then
        return default
    end
    return value
end

--[[
功能：安全获取数值，处理nil和无效值
参数：
  value: 要检查的值
  default: 默认值
返回值：数值或默认值
]]
function _M.safe_number(value, default)
    local num = tonumber(value)
    if num == nil then
        return default
    end
    return num
end

--[[
功能：日志输出格式化后的IMEI
参数：
  imei: IMEI字符串
返回值：格式化后的IMEI，未知时返回默认值
]]
function _M.format_imei(imei)
    return _M.safe_string(imei, "000000000000000")
end

return _M
