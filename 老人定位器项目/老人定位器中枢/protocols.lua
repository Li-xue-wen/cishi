module(..., package.seeall)

local startCode="@ELDER02"
local imeiStr=mobile.imei()

local PWM_ID = 1
local beep_task = nil  -- 用于存储任务引用
local stop_beep = false  -- 用于控制任务停止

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
        -- log.info("adc", "滑动平均后电压值:", filteredV)

        if filteredV >= 4150 then
            batV = 100
        elseif filteredV <= 3200 then
            batV = 0
        else
            -- 线性拟合：3300~4150 -> 0%~100%
            batV = math.floor((filteredV - 3200) * 100 / (4150 - 3200))
        end
    end
    adc.close(adc.CH_VBAT)
    return batV
end

-- 电量打印：每秒一次（独立于心跳上报）
sys.timerLoopStart(function()
    log.info("当前设备电量：", getBattery(), "%")
end, 1000)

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

--01    心跳上报，设备电量，4G信号强度，物联网卡的iccid
function pushBeatData()
    local iccid = ""
    if mobile.iccid() then
       iccid= mobile.iccid()
    end
    local mqttData =  pushDataProtocols("01",getBattery()..","..mobile.csq()..","..VERSION..","..iccid)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end
--26    SOS报警数据（idStr为串口收到的2字节ID，格式"XX XX"，如"00 01"）
function pushAlarmData(idStr)
    local mqttData =  pushDataProtocols("26","SOS,"..idStr)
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
    pushReplyMsg=pushReplyMsg, 
    pushBeatData=pushBeatData,
    pushAlarmData=pushAlarmData,
    pushReplyMsg_FOTA=pushReplyMsg_FOTA
}