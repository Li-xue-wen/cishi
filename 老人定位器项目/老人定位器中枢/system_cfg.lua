--module(...)
module(..., package.seeall)

mqtt_broker = {
    broker_type = "0", -- "0": mosquitto, "1": aliP2P, "2": aliTSL
    
    domain = "116.62.161.117",
    port = 1883,
    client_id = "",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "ElderLocation-Ecc",
    fota_topic = "fota_topic/",

    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

pushTime={
    heartTime=60      -- 默认心跳上报间隔：1分钟（单位:秒）
}

_G.key = "3684364135434515"
_G.iv = "6841578526328638"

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
    if k == "heartTime" then
        pushTime.heartTime = v
        sys.publish("heartpush")    --发送心跳间隔消息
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
        mqtt_broker.pub_topic = "ElderLocation-Ecc"
        
        local savedPushTime = fskv.get("pushTime")
        if savedPushTime and savedPushTime.heartTime ~= nil
            and savedPushTime.heartTime >= 0 and savedPushTime.heartTime <= 300 then
            -- 原表赋值，确保导出的 system_cfg.pushTime 能读取到持久化配置（包括0）
            pushTime.heartTime = savedPushTime.heartTime
        end
        log.info("读取fskv参数配置",json.encode(pushTime))
        log.info("读取fskv参数配置",mqtt_broker,json.encode(mqtt_broker))
    else
        log.error("fskv", "this demo need fskv")
    end

    sys.publish("heartpush")    -- 按最终配置重建心跳定时器，支持持久化的0值
    sys.wait(3000)
end)

function getMqttBroker()
    if fskv then
        fskv.init()
        mqtt_broker= fskv.get("mqtt_broker") or mqtt_broker
        mqtt_broker.pub_topic = "ElderLocation-Ecc"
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
    getMqttBroker=getMqttBroker
}