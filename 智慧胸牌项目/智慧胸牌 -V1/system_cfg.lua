--module(...)
module(..., package.seeall)

mqtt_broker = {
    broker_type = "0", -- "0": mosquitto, "1": aliP2P, "2": aliTSL
    
    domain = "116.62.161.117",
    port = 1883,
    client_id = "",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "SmartBadge",
    fota_topic = "fota_topic/",

    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

pushTime={
    scanMode="BT_SCAN",       --扫描模式  WIFI_SCAN  BT_SCAN  NO_SCAN
    gpsTime=60,
    heartTime=60,
    scanTime=60
}

_G.key = "3684364135434515"
_G.iv = "6841578526328638"
_G.scanMode = ""
_G.blescan = false
_G.wifiscan = false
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
    if k == "gpsTime" then
        pushTime.gpsTime = v
        sys.publish("gpspush")      --发送定位间隔消息
    elseif k == "heartTime" then
        pushTime.heartTime = v
        sys.publish("heartpush")    --发送心跳间隔消息
    elseif k == "scanMode" then
        pushTime.scanMode = v
        sys.publish("modepush")   --发送扫描模式消息
    elseif k == "scanTime" then
        pushTime.scanTime = v
        sys.publish("scanpush")     --发送扫描间隔消息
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

    sys.wait(3000)
end)

function getMqttBroker()
    if fskv then
        fskv.init()
        mqtt_broker= fskv.get("mqtt_broker") or mqtt_broker
        log.info("读取fskv参数配置",json.encode(mqtt_broker))
    else
        log.error("fskv", "this demo need fskv")
    end
end

function getPushTime()
    if fskv then
        fskv.init()
        pushTime=fskv.get("pushTime") or pushTime
        log.info("读取fskv参数配置",json.encode(pushTime))
    else
        log.error("fskv", "this demo need fskv")
    end
end

return {
    mqtt_broker = mqtt_broker,
    pushTime=pushTime,
    saveMqttBroker=saveMqttBroker,
    savePushTime=savePushTime,
    getMqttBroker=getMqttBroker,
    getPushTime=getPushTime
}