module(..., package.seeall)
local startCode="@SAH01"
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
        log.info("adc", adc.get(adc.CH_VBAT))  -- 返回值有1个, 仅计算值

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

--01    心跳上报，设备电量，4G信号强度，物联网卡的iccid，GPS标识(A：代表收到GPS，V:代表没有收到GPS)
function pushBeatData()
    log.debug("pushBeatData",getBattery())
    local iccid = ""
    local isGpsFix = libgnss.isFix() and "A" or "V"
    if mobile.iccid() then
       iccid= mobile.iccid()
    end
    local mqttData =  pushDataProtocols("01",getBattery()..","..mobile.csq()..","..iccid..","..isGpsFix)
    log.debug("pushBeatData",mqttData)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--02  GPS上报
function pushGpsData(gpsInfo)
    local mqttData =  pushDataProtocols("02",gpsInfo)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--03    惯性导航上报
function pushGyroscope(anData,acData,maData)
    local mqttData =  pushDataProtocols("03",anData..","..acData..","..maData)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--04    Wi-Fi扫描上报
function pushWifiScan(wifiData)
    local mqttData =  pushDataProtocols("04",wifiData)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--05    蓝牙扫描上报
function pushBtScan(wifiData)
    local mqttData =  pushDataProtocols("05",wifiData)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--06    SOS报警数据
function pushAlarmData()
    local mqttData =  pushDataProtocols("06","1")
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--07    基站定位上上报
function pushLbsData(lat,lng)
    local mqttData =  pushDataProtocols("07",lat..","..lng)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--跌倒上报
function pushFallAlarm()
    local mqttData = pushDataProtocols("09","01")
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--穿戴检测上报
function pushTouchStatus(touchStatus)
    local mqttData =  pushDataProtocols("10","00,"..touchStatus)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end

--录音数据上报
function pushRecordData(recordData)
    local mqttData = pushDataProtocols("11",recordData)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end


--发送回复消息
--0：代表执行成功1：帧格式错误2：IMEI 错误3：CRC32 错误4：指令错误5：数据错误
function pushReplyMsg(status)
    local mqttData =  pushDataProtocols("EE",status)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, mqttData)
end


--手动返回一个table，包含了上面的函数
return {
    getBattery=getBattery,
    pushFallAlarm = pushFallAlarm,
    pushGpsData=pushGpsData,
    pushTouchStatus=pushTouchStatus,
    pushWifiScan=pushWifiScan,
    pushLbsData=pushLbsData,
    pushReplyMsg=pushReplyMsg,
    pushBeatData=pushBeatData,
    pushRecordData=pushRecordData,
    pushBtScan=pushBtScan,
    pushAlarmData=pushAlarmData,
    pushGyroscope=pushGyroscope
}