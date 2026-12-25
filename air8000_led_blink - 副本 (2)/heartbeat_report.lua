--[[
@module  heartbeat_report
@summary 心跳数据上报（协议参考安全头盔项目）
@version 1.0
@date    2026.12.23
@usage
1、每10秒上报一次心跳数据帧
2、帧格式（与安全头盔项目一致）：
   @SAH01,<IMEI>,01,<电量>,<CSQ>,<ICCID>,<GPS标志>,<CRC32>*
   GPS标志：A=已定位，V=未定位；CRC32计算范围为 <IMEI>,01,<数据部分>
]]

local mqtt_client = require("mqtt_config")
local gps_report = require("gps_report")

-- ==================== 上报协议配置 ====================
local PROTOCOL_START = "@SAH01"       -- 协议起始标识
local FRAME_TYPE_HEARTBEAT = "01"     -- 心跳数据帧类型
local HEARTBEAT_INTERVAL = 10         -- 心跳上报间隔（秒）

-- ==================== 电池电量状态 ====================
local battery_level = 80              -- 当前电量百分比（默认80，ADC读取失败时沿用）
local battery_voltage = 0             -- 当前电池电压（V）
local voltage_history = {}            -- 电压历史表（滑动平均滤波）

-- 读取电池电量（ADC CH_VBAT通道，3300mV=0%，4200mV=100%）
local function read_battery()
    if not adc then
        log.warn("BATTERY", "ADC模块不可用")
        return battery_level
    end

    local ok = pcall(function()
        if adc.open(adc.CH_VBAT) then
            local v = adc.get(adc.CH_VBAT)

            -- 滑动平均滤波（最近10次采样）
            table.insert(voltage_history, v)
            if #voltage_history > 10 then
                table.remove(voltage_history, 1)
            end

            local sum = 0
            for _, val in ipairs(voltage_history) do
                sum = sum + val
            end
            local filteredV = math.floor(sum / #voltage_history)
            battery_voltage = filteredV / 1000

            if filteredV >= 4200 then
                battery_level = 100
            elseif filteredV <= 3300 then
                battery_level = 0
            else
                battery_level = math.floor((filteredV - 3300) * 100 / (4200 - 3300))
            end

            adc.close(adc.CH_VBAT)
            log.info("BATTERY", "原始电压", v, "mV", "滤波后", filteredV, "mV", "电量", battery_level .. "%")
        else
            log.warn("BATTERY", "ADC通道打开失败")
        end
    end)

    if not ok then
        log.warn("BATTERY", "读取异常，沿用上次电量", battery_level)
    end

    return battery_level
end

-- ==================== 心跳上报任务 ====================
sys.taskInit(function()
    sys.waitUntil("IP_READY")

    while true do
        sys.wait(HEARTBEAT_INTERVAL * 1000)

        if not mqtt_client.is_ready() then
            log.info("HEART", "MQTT未连接，跳过本次心跳")
        else
            local imei = mobile.imei() or "000000000000000"
            local battery = read_battery()
            local csq = mobile.csq() or 0
            local iccid = mobile.iccid() or "00000000000000000000"
            local gps_flag = gps_report.is_fixed() and "A" or "V"

            -- 组装数据部分
            local data_part = string.format("%d,%d,%s,%s", battery, csq, iccid, gps_flag)

            -- 计算CRC32并组装完整帧
            local crc = string.format("%08x", crypto.crc32(string.format("%s,%s,%s", imei, FRAME_TYPE_HEARTBEAT, data_part)))
            local heartbeat_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_HEARTBEAT, data_part, crc)

            mqtt_client.publish(mqtt_client.topic, heartbeat_msg, 1)
            log.info("HEART", "上报心跳", "电量", battery, "信号", csq, "GPS", gps_flag)
        end
    end
end)
