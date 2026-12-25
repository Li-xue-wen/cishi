--[[
@module gnss
@summary GPS定位备选模块
@version 1.0
@date 2026.05.10
@description
当exgnss模块不可用时的备选GPS模块。
提供与exgnss兼容的接口，方便代码移植。
注意：此模块仅提供模拟数据，实际项目中应使用exgnss模块
]]

local _M = {}

-- 模拟GPS状态
local gps_fixed = false
local gps_data = {
    lat = 31.2304,   -- 模拟纬度（北京附近）
    lng = 121.4737,  -- 模拟经度
    speed = 0,
    heading = 0,
    satellites = 0
}

--[[
功能：设置GPS参数
参数：opts - GPS配置选项表
返回值：true
]]
function _M.setup(opts)
    log.info("GNSS", "模拟GPS模块初始化")
    return true
end

--[[
功能：打开GPS模块
参数：
  mode - 工作模式
  params - 参数表（包含tag、cb等）
返回值：true
]]
function _M.open(mode, params)
    log.info("GNSS", "模拟GPS已启动")
    -- 模拟定位成功
    sys.taskInit(function()
        sys.wait(5000)  -- 模拟5秒后定位成功
        gps_fixed = true
        gps_data.satellites = 8
        gps_data.speed = 1.2
        -- 发送定位状态事件
        sys.publish("GNSS_STATE", "FIXED", os.time())
        if params and params.cb then
            params.cb(params.tag)
        end
    end)
    return true
end

--[[
功能：关闭GPS模块
参数：
  mode - 工作模式
  params - 参数表
返回值：true
]]
function _M.close(mode, params)
    gps_fixed = false
    log.info("GNSS", "模拟GPS已关闭")
    sys.publish("GNSS_STATE", "CLOSE", os.time())
    return true
end

--[[
功能：关闭所有GPS应用
]]
function _M.close_all()
    gps_fixed = false
    log.info("GNSS", "关闭所有模拟GPS应用")
    sys.publish("GNSS_STATE", "CLOSE", os.time())
end

--[[
功能：检查GPS应用是否活跃
参数：
  mode - 工作模式
  params - 参数表
返回值：true表示活跃，false表示不活跃
]]
function _M.is_active(mode, params)
    return gps_fixed
end

--[[
功能：获取最后一次定位结果
返回值：定位数据表，包含lat、lng等字段
]]
function _M.last_loc()
    if gps_fixed then
        return {
            lat = gps_data.lat,
            lng = gps_data.lng,
            speed = gps_data.speed,
            heading = gps_data.heading
        }
    end
    return nil
end

--[[
功能：获取RMC格式数据
参数：
  decimals - 小数位数
返回值：RMC数据JSON字符串
]]
function _M.rmc(decimals)
    decimals = decimals or 7
    local data = {
        utc = os.date("%H%M%S"),
        status = gps_fixed and "A" or "V",
        lat = string.format("%." .. decimals .. "f", gps_data.lat),
        lat_dir = "N",
        lng = string.format("%." .. decimals .. "f", gps_data.lng),
        lng_dir = "E",
        speed = gps_data.speed,
        heading = gps_data.heading,
        date = os.date("%d%m%y"),
        mag_var = "",
        mag_dir = ""
    }
    return data
end

-- 常量定义
_M.DEFAULT = 1
_M.TIMER = 2
_M.TIMERORSUC = 3

return _M