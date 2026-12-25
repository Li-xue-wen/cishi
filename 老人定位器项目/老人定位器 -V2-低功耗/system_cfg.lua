--module(...)
module(..., package.seeall)

mqtt_broker = {
    broker_type = "0", -- "0": mosquitto, "1": aliP2P, "2": aliTSL
    
    domain = "116.62.161.117",
    port = 1883,
    client_id = "",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "ElderLocation",
    fota_topic = "fota_topic/",

    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

pushTime={
    gpsTime=60,--GPS上报60秒上报一次
    heartTime=60,--心跳间隔60秒上报一次60秒
}

--PSM+ 休眠时长（秒），默认600（10分钟），范围 600~7200（10分钟~2小时），AT+SLEEPTIMESET 可改
sleepTime = 600

--保存休眠时长
function saveSleepTime(v)
    if fskv then
        fskv.init()
        fskv.set("sleepTime", v)
        log.info("保存fskv sleepTime", v)
    else
        log.error("fskv", "this demo need fskv")
    end
end

--读取休眠时长（秒）
function getSleepTime()
    if fskv then
        fskv.init()
        local v = fskv.get("sleepTime")
        if type(v) == "number" and v > 0 then
            return v
        end
    end
    return sleepTime
end

--寻找模式GPS上报间隔（秒），默认60，范围 1~60，AT+GPSTIMESET 可改（心跳固定60秒，不受此影响）
findGpsTime = 60

--保存寻找模式GPS上报间隔
function saveFindGpsTime(v)
    if fskv then
        fskv.init()
        fskv.set("findGpsTime", v)
        log.info("保存fskv findGpsTime", v)
    else
        log.error("fskv", "this demo need fskv")
    end
end

--读取寻找模式GPS上报间隔（秒）
function getFindGpsTime()
    if fskv then
        fskv.init()
        local v = fskv.get("findGpsTime")
        if type(v) == "number" and v >= 1 and v <= 60 then
            return v
        end
    end
    return findGpsTime
end

--寻找模式开关：1 开启（不休眠，心跳+GPS 每分钟上报一次），0 关闭（常规低功耗）
findMode = 0

--保存寻找模式开关
function saveFindMode(v)
    if fskv then
        fskv.init()
        fskv.set("findMode", v)
        log.info("保存fskv findMode", v)
    else
        log.error("fskv", "this demo need fskv")
    end
end

--读取寻找模式开关
function getFindMode()
    if fskv then
        fskv.init()
        local v = fskv.get("findMode")
        if v == 0 or v == 1 then
            return v
        end
    end
    return findMode
end

--通话白名单：只有这几个号码能呼入（本设备只做接听，不主动拨号）
-- fskv key：wl_num_1 / wl_num_2 / wl_num_3；总开关 wl_on（1=开 0=关）
whitelist = {"", "", ""}
whitelistOn = 1

--保存白名单号码：prio 优先级 1~3，number 号码
function saveWhitelist(prio, number)
    prio = tonumber(prio)
    if not prio or prio < 1 or prio > 3 then
        return false
    end
    whitelist[prio] = number or ""
    if fskv then
        fskv.init()
        fskv.set("wl_num_" .. prio, whitelist[prio])
        log.info("保存fskv 白名单" .. prio, whitelist[prio])
    else
        log.error("fskv", "this demo need fskv")
    end
    return true
end

--删除白名单号码：prio 优先级 1~3
function delWhitelist(prio)
    prio = tonumber(prio)
    if not prio or prio < 1 or prio > 3 then
        return false
    end
    whitelist[prio] = ""
    if fskv then
        fskv.init()
        if fskv.del then
            fskv.del("wl_num_" .. prio)
        else
            fskv.set("wl_num_" .. prio, "")
        end
        log.info("删除fskv 白名单" .. prio)
    else
        log.error("fskv", "this demo need fskv")
    end
    return true
end

--读取白名单号码（返回内部表 { [1], [2], [3] }）
function getWhitelist()
    if fskv then
        fskv.init()
        for i = 1, 3 do
            local v = fskv.get("wl_num_" .. i)
            if type(v) == "string" and #v > 0 then
                whitelist[i] = v
            end
        end
    end
    return whitelist
end

--保存白名单总开关：1 开启（只接白名单号码），0 关闭（所有来电都接）
function saveWhitelistOn(v)
    whitelistOn = (v == 1 or v == true) and 1 or 0
    if fskv then
        fskv.init()
        fskv.set("wl_on", whitelistOn)
        log.info("保存fskv 白名单开关", whitelistOn)
    else
        log.error("fskv", "this demo need fskv")
    end
    return true
end

--读取白名单总开关
function getWhitelistOn()
    if fskv then
        fskv.init()
        local v = fskv.get("wl_on")
        if v == 0 or v == 1 then
            return v
        end
    end
    return whitelistOn
end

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
    if k == "gpsTime" then
        pushTime.gpsTime = v
        sys.publish("gpspush")      --发送GPS上报消息
    elseif k == "heartTime" then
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
        log.info("读取fskv参数配置",json.encode(pushTime))
    else
        log.error("fskv", "this demo need fskv")
    end
end


return {
    mqtt_broker = mqtt_broker,
    pushTime=pushTime,
    sleepTime=sleepTime,
    findMode=findMode,
    findGpsTime=findGpsTime,
    saveFindGpsTime=saveFindGpsTime,
    getFindGpsTime=getFindGpsTime,
    saveMqttBroker=saveMqttBroker,
    savePushTime=savePushTime,
    getMqttBroker=getMqttBroker,
    saveSleepTime=saveSleepTime,
    getSleepTime=getSleepTime,
    saveFindMode=saveFindMode,
    getFindMode=getFindMode,
    whitelist=whitelist,
    whitelistOn=whitelistOn,
    saveWhitelist=saveWhitelist,
    delWhitelist=delWhitelist,
    getWhitelist=getWhitelist,
    saveWhitelistOn=saveWhitelistOn,
    getWhitelistOn=getWhitelistOn
}