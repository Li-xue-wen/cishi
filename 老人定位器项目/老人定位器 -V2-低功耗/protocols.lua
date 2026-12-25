module(..., package.seeall)

local startCode="@ELDER01"
local imeiStr=mobile.imei()

-- 电压历史表
local voltageHistory = {}

-- 滑动平均函数
local function slidingAverage(newValue)
    table.insert(voltageHistory, newValue)
    if #voltageHistory > 10 then  -- 保留最近10个数据
        table.remove(voltageHistory, 1)
    end
    local sum = 0
    for _, v in ipairs(voltageHistory) do
        sum = sum + v
    end
    return math.floor(sum / #voltageHistory)
end

--查询电量
function getBattery()
    local batV = 0
    if adc.open(adc.CH_VBAT) then
        -- log.info("adc", adc.get(adc.CH_VBAT))  -- 返回值有1个, 仅计算值

        local v=adc.get(adc.CH_VBAT)
        local filteredV = slidingAverage(v)
        log.info("adc", "滑动平均后电压值:", filteredV)

        if filteredV >= 4200 then
            batV = 100
        elseif filteredV <= 3300 then
            batV = 0
        else
            -- 线性拟合：3300~4200 -> 0%~100%
            batV = math.floor((filteredV - 3300) * 100 / (4200 - 3300))
        end
        log.info("当前设备电量：",batV,"%")
    end
    adc.close(adc.CH_VBAT)
    return batV
end

local function pushDataProtocols(dataType,dataStr)
    local dataBody= startCode..","..imeiStr..","..dataType..","..dataStr
    local crc32Str= crypto.crc32(dataBody..",")
    local proData= dataBody..","..string.format("%x",crc32Str).."*"
    log.debug("pushDataProtocols",dataType,dataStr,proData)
    return proData
end

local function ReturnDataProtocols(dataType,dataStr,msgtype)
    local dataBody= startCode..","..imeiStr..","..dataType..","..msgtype..","..dataStr
    local crc32Str= crypto.crc32(dataBody..",")
    local proData= dataBody..","..string.format("%x",crc32Str).."*"
    log.debug("pushDataProtocols",dataType,dataStr,proData)
    return proData
end

--01    心跳上报，设备电量，4G信号强度，物联网卡的iccid，GPS标识(A：代表收到GPS，V:代表没有收到GPS)
function pushBeatData()
    -- log.debug("pushBeatData",getBattery())
    local iccid = ""
    local isGpsFix = exgnss.is_fix() and "A" or "V"
    if mobile.iccid() then
       iccid= mobile.iccid()
    end
    local mqttData =  pushDataProtocols("01",getBattery()..","..mobile.csq()..","..VERSION..","..iccid..","..isGpsFix)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--31    运行状态上报：当前休眠时间（秒），当前模式（0=低功耗模式 1=寻找模式）
function pushModeData()
    local sleepSec = system_cfg.getSleepTime()
    local mode = _G.lp_find_mode or 0
    local mqttData =  pushDataProtocols("31",sleepSec..","..mode)
    log.debug("pushModeData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--02  GPS上报
function pushGpsData(gpsInfo)
    local mqttData =  pushDataProtocols("02",gpsInfo)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--06  SOS报警触发
function pushAlarmData()
    local mqttData =  pushDataProtocols("06","1")
    log.debug("pushAlarmData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--发送回复消息
--0：代表执行成功1：帧格式错误2：IMEI 错误3：CRC32 错误4：指令错误5：数据错误
function pushReplyMsg(msgtype,status)
    local mqttData =  ReturnDataProtocols("EE",status,msgtype)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

function pushReplyMsg_FOTA(msgtype,status)
    local mqttData =  ReturnDataProtocols("EF",status,msgtype)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--手动返回一个table，包含了上面的函数
return {
    getBattery=getBattery,
    pushGpsData=pushGpsData,
    pushReplyMsg=pushReplyMsg, 
    pushBeatData=pushBeatData,
    pushModeData=pushModeData,
    pushAlarmData=pushAlarmData,
    pushReplyMsg_FOTA=pushReplyMsg_FOTA
}