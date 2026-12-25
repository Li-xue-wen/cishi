-- ============================================================
-- exgnss.lua - 轻量兼容层
-- 新 gnss.lua 已改为 测试/main.lua 风格（直接uart+自行解析NMEA）
-- 本文件仅保留其他模块实际调用到的接口作为兼容代理，避免修改 flashled.lua/protocols.lua
-- ============================================================

local exgnss = {}

-- 旧版常量（旧 gnss.lua 里传参用，保持数值一致）
exgnss.DEFAULT    = 1
exgnss.TIMERORSUC = 2
exgnss.TIMER      = 3

-- ==================== 被其他模块实际调用的接口 ====================

-- flashled.lua L72: if exgnss.is_fix() then
-- protocols.lua L70: local isGpsFix = exgnss.is_fix() and "A" or "V"
function exgnss.is_fix()
    if _G.gps_fixed ~= nil then return _G.gps_fixed end
    return false
end

-- 旧 gnss.lua 里：local rmc = exgnss.rmc(2)  虽然现在新 gnss.lua 不用了
-- 但为防止其他文件可能引用，保留此代理（返回 _G.gps_last_rmc + 兼容字段）
function exgnss.rmc(id)
    local r = _G.gps_last_rmc or {}
    -- 补充旧代码期待的字段名映射
    return {
        valid     = r.valid or false,
        course    = tonumber(r.course_raw) or 0,
        lat       = _G.gps_lat or 0,
        lng       = _G.gps_lng or 0,
        speed     = tonumber(r.speed_raw) or 0,
        variation = tonumber(r.variation_raw) or 0,
        time      = r.time,
        date      = r.date
    }
end

-- 返回最近一次定位位置，兼容其他可能的调用
function exgnss.last_loc()
    return {
        lat = _G.gps_lat or 0,
        lng = _G.gps_lng or 0,
        valid = _G.gps_fixed or false
    }
end

-- ==================== 旧版 setup/open/close_all 接口（NO-OP） ====================
-- 新 gnss.lua 已直接自己做 uart.setup/uart.on，这些函数改为空实现

function exgnss.setup(opts)
    log.info("exgnss", "[兼容层] setup 已忽略，GPS初始化由 gnss.lua 直接完成。传入 opts:",
        type(opts) == "table" and (opts.uart and "uart="..opts.uart or "") or "")
    exgnss.opts = opts or {}
end

function exgnss.open(mode, para)
    log.info("exgnss", "[兼容层] open 已忽略 mode=" .. tostring(mode) ..
        " tag=" .. tostring(para and para.tag or "nil"))
    -- 兼容：模拟一次 DEFAULT 模式回调，避免某些代码等不到回调僵死
    if mode == exgnss.DEFAULT and para and type(para.cb) == "function" then
        sys.taskInit(function()
            sys.wait(500)
            -- 由 gnss.lua 里真正的数据驱动定位，这里不再触发
        end)
    end
end

function exgnss.close(mode, para)
    log.info("exgnss", "[兼容层] close 已忽略 mode=" .. tostring(mode) ..
        " tag=" .. tostring(para and para.tag or "nil"))
end

function exgnss.close_all()
    log.info("exgnss", "[兼容层] close_all 已忽略")
end

function exgnss.is_active(mode, para)
    -- 只要 gnss 初始化任务跑了就认为 active
    return true
end

return exgnss
