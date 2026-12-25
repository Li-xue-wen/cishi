--module(...)
module(..., package.seeall)

--主板外设电源控制
local m_power = gpio.setup(27, 1)

mqtt_broker = {
    broker_type = "0", -- "0": mosquitto, "1": aliP2P, "2": aliTSL
    
    domain = "116.62.161.117",
    port = 1883,
    client_id = "",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "SafetyHelmet",
    voice_topic = "",

    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

pushTime={
    gpsTime=100,
    scanMode="WIFI_SCAN",
    scanTime=100,
    lbsTime=100,
    heartTime=60,
    instime=1000
}

--保存MQTT服务器配置
function saveMqttBroker(mqtt_broker)
    log.info("保存fskv 前 mqtt_broker", json.encode(mqtt_broker))
    if fskv then
        fskv.init()
        fskv.set("mqtt_broker", mqtt_broker)
        log.info("保存fskv mqtt_broker", json.encode(mqtt_broker))
        --sys.publish("mqttpush")
        sys.timerStart(pm.reboot, 3000)
    else
        log.error("fskv", "this demo need fskv")
    end
end

--保存上报时间
function savePushTime(k,v)
    if k == "scanMode" then
        pushTime.scanMode = v
        sys.publish("wifiscan")     --发送WiFi蓝牙扫描信息修改
    elseif k == "scanTime" then
        pushTime.scanTime = v
        sys.publish("wifiscan")     --发送wifi或蓝牙上报消息
    elseif k == "gpsTime" then
        pushTime.gpsTime = v
        sys.publish("gpspush")      --发送GPS上报消息
    elseif k == "lbsTime" then
        pushTime.lbsTime = v
        sys.publish("wifiscanpush") --发送基站定位消息
    elseif k == "heartTime" then
        pushTime.heartTime = v
        sys.publish("heartpush")    --发送心跳间隔消息
    elseif k == "instime" then      --发送惯导数据
        pushTime.instime = v
        sys.publish("instimepush")
    end
    if fskv then
        fskv.init()
        fskv.set("pushTime", pushTime)
        log.info("保存fskv pushTime", json.encode(pushTime))
    else
        log.error("fskv", "this demo need fskv")
    end
end

sys.taskInit(function()
    if fskv then
        fskv.init()
        mqtt_broker= fskv.get("mqtt_broker") or mqtt_broker
        
        pushTime=fskv.get("pushTime") or pushTime
        log.info("读取fskv参数配置",json.encode(pushTime))
        log.info("读取fskv参数配置",mqtt_broker,json.encode(mqtt_broker))
    else
        log.error("fskv", "this demo need fskv")
    end
end)

function getMqttBroker()
    if fskv then
        fskv.init()
        mqtt_broker= fskv.get("mqtt_broker") or mqtt_broker
        log.info("读取fskv参数配置",json.encode(pushTime))
    else
        log.error("fskv", "this demo need fskv")
    end
end

sys.subscribe("m_power", function(state)
    if state==1 then
        log.info("开启主板外设电源")
        m_power(1)
    else
        log.info("关闭主板外设电源")
        m_power(0)
    end

end)

return {
    mqtt_broker = mqtt_broker,
    pushTime=pushTime,
    saveMqttBroker=saveMqttBroker,
    savePushTime=savePushTime,
    getMqttBroker=getMqttBroker
}