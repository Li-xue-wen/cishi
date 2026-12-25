module(..., package.seeall)
local startCode="@UAV01"
local imeiStr=mobile.imei()

--查询电量
function getBattery()
    local batV = 0
    if adc.open(adc.CH_VBAT) then
        log.info("adc", adc.read(adc.CH_VBAT)) -- 返回值有2个, 原始值和计算值,通常只需要后者
        log.info("adc", adc.get(adc.CH_VBAT))  -- 返回值有1个, 仅计算值
        b=adc.get(adc.CH_VBAT)
        if b>=4200 then
            batV=100
        elseif b>=4060 then
            batV=90
        elseif b>=3980 then
            batV=80
        elseif b>=3920 then
            batV=70
        elseif b>=3870 then
            batV=60
        elseif b>=3820 then
            batV=50
        elseif b>=3790 then
            batV=40
        elseif b>=3770 then
            batV=30
        elseif b>=3740 then
            batV=20
        elseif b>=3680 then
            batV=10
        elseif b>=3450 then
            batV=5
        end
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


--07    基站定位上上报
function pushLbsData(lat,lng)
    local mqttData =  pushDataProtocols("07",lat..","..lng)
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
    pushGpsData=pushGpsData,
    pushLbsData=pushLbsData,
    pushReplyMsg=pushReplyMsg,
    pushBeatData=pushBeatData
}