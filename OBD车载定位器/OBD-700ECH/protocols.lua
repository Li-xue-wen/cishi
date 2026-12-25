local system_cfg = require("system_cfg")

local M = {}
local startCode = "@Car"
local imeiStr = mobile.imei()
local voltageHistory = {}

local function slidingAverage(newValue)
    table.insert(voltageHistory, newValue)
    if #voltageHistory > 10 then
        table.remove(voltageHistory, 1)
    end
    local sum = 0
    for _, v in ipairs(voltageHistory) do
        sum = sum + v
    end
    return math.floor(sum / #voltageHistory)
end

-- 查询心跳报文使用的设备电量
function M.getBattery()
    local batV = 0
    if adc.open(adc.CH_VBAT) then
        local filteredV = slidingAverage(adc.get(adc.CH_VBAT))
        if filteredV >= 4000 then
            batV = 100
        elseif filteredV <= 3000 then
            batV = 0
        else
            batV = math.floor((filteredV - 3000) * 100 / (4000 - 3000))
        end
        log.info("当前设备电量：", batV, "%")
    end
    adc.close(adc.CH_VBAT)
    return batV
end

local function pushDataProtocols(dataType, dataStr)
    local dataBody = startCode .. "," .. imeiStr .. "," .. dataType .. "," .. dataStr
    local crc32Str = crypto.crc32(dataBody .. ",")
    local proData = dataBody .. "," .. string.format("%x", crc32Str) .. "*"
    log.debug("pushDataProtocols", dataType, dataStr, proData)
    return proData
end

local function ReturnDataProtocols(dataType, dataStr, msgtype)
    local dataBody = startCode .. "," .. imeiStr .. "," .. dataType .. "," .. msgtype .. "," .. dataStr
    local crc32Str = crypto.crc32(dataBody .. ",")
    return dataBody .. "," .. string.format("%x", crc32Str) .. "*"
end

local function publishData(mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA", UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

-- 01 心跳：电量、4G信号、版本、ICCID、GPS定位状态
function M.pushBeatData()
    local iccid = mobile.iccid() or ""
    local isGpsFix = _G.gps_fixed and "A" or "V"
    local mqttData = pushDataProtocols("01", M.getBattery() .. "," .. mobile.csq() .. "," .. VERSION .. "," .. iccid .. "," .. isGpsFix)
    log.debug("pushBeatData", mqttData)
    publishData(mqttData)
end

-- 02 GPS定位数据上报
function M.pushGpsData(gpsInfo)
    local mqttData = pushDataProtocols("02", gpsInfo)
    log.debug("pushGpsData", mqttData)
    publishData(mqttData)
end

-- AT指令应答：0成功，4指令错误，5数据错误
function M.pushReplyMsg(msgtype, status)
    local mqttData = ReturnDataProtocols("EE", status, msgtype)
    log.debug("pushReplyMsg", mqttData)
    publishData(mqttData)
end

-- FOTA应答：1下载成功，0下载或校验失败
function M.pushReplyMsg_FOTA(msgtype, status)
    local mqttData = ReturnDataProtocols("EF", status, msgtype)
    log.debug("pushReplyMsg_FOTA", mqttData)
    publishData(mqttData)
end

return M
