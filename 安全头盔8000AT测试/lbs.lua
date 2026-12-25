--[[
@module lbs
@summary LBS基站定位模块
@version 2.7
@date 2026.05.10
@description
LBS基站定位数据采集。
提供：
- 基站定位数据采集（使用lbsLoc2模块）
- 定位状态查询
- 定位数据获取
依赖lbsLoc2模块实现基站定位功能
注意：室内或基站稀少区域可能定位失败
]]

-- 引入配置模块
local config = require("config")

-- 引入lbsLoc2模块（合宙基站定位模块）
local lbsLoc2 = require("lbsLoc2")

local _M = {}

-- LBS状态变量（模块内部使用）
local lbs_lat = nil
local lbs_lng = nil
local lbs_time = nil

--[[
功能：获取LBS定位数据
返回值：数据表，包含以下字段：
  - lat: 纬度（度格式）
  - lng: 经度（度格式）
  - time: 定位时间戳
注意：定位失败时返回nil
]]
function _M.get_data()
    if not lbs_lat or not lbs_lng then
        return nil
    end
    return {
        lat = lbs_lat,
        lng = lbs_lng,
        time = lbs_time
    }
end

--[[
功能：获取经纬度（简写版本）
返回值：纬度, 经度（未定位时返回nil, nil）
]]
function _M.get_position()
    return lbs_lat, lbs_lng
end

--[[
功能：获取当前上报间隔
返回值：间隔秒数
]]
function _M.get_report_interval()
    local intervals = config.get_report_intervals()
    return intervals.lbs
end

--[[
功能：使用lbsLoc2模块进行基站定位
参数：
  timeout: 超时时间（毫秒）
返回值：
  result: 成功返回true，失败返回false
  lat: 纬度
  lng: 经度
]]
local function lbs_request(timeout)
    -- 直接调用lbsLoc2.request进行定位
    -- 参数：超时时间（毫秒）
    local lat, lng, t = lbsLoc2.request(timeout or 5000)
    
    if lat and lng then
        log.info("LBS", "定位成功（lbsLoc2）",
            string.format("%.6f", lat),
            string.format("%.6f", lng))
        return true, lat, lng, t
    else
        log.warn("LBS", "定位失败（lbsLoc2）")
        return false, nil, nil, nil
    end
end

--[[
功能：LBS基站定位采集任务
执行流程：
  1. 等待4G网络就绪
  2. 每60秒采集一次基站定位
  3. 请求基站信息（mobile.reqCellInfo）
  4. 使用lbsLoc2模块进行定位
  5. 成功时保存数据，失败时保留上次数据
说明：
  - 使用lbsLoc2模块进行基站定位（合宙官方模块）
  - lbsLoc2内部会自动获取基站信息并调用定位服务
  - LBS定位依赖基站信息，室内或基站稀少区域可能失败
  - 定位失败时不清除旧数据，保留上次的有效定位
]]
function _M.init()
    -- 获取网络配置
    local net_cfg = config.get_network_config()

    -- 启动LBS采集任务
    sys.taskInit(function()
        -- 等待4G网络适配器就绪
        while not socket.adapter(socket.dft()) do
            sys.waitUntil("IP_READY", 1000)
        end
        log.info("LBS", "网络就绪，开始基站定位采集（lbsLoc2）")

        -- 主循环
        while true do
            -- 请求基站信息（15秒超时）
            mobile.reqCellInfo(15)
            -- 等待基站信息更新完成（最多等待3秒）
            sys.waitUntil("CELL_INFO_UPDATE", 3000)

            -- 使用lbsLoc2模块进行定位
            -- 将秒转换为毫秒
            local timeout_ms = (net_cfg.lbs_request_timeout or 5) * 1000
            local success, lat, lng, t = lbs_request(timeout_ms)
            
            if success and lat and lng then
                lbs_lat = lat
                lbs_lng = lng
                lbs_time = t or os.time()
                log.info("LBS", "定位成功",
                    string.format("%.6f", lat),
                    string.format("%.6f", lng))
            else
                log.warn("LBS", "定位失败")
                -- 注意：定位失败时不清除旧数据，保留上次的有效定位
            end

            -- 等待下次采集
            sys.wait(config.get_lbs_interval())
        end
    end)
end

return _M
