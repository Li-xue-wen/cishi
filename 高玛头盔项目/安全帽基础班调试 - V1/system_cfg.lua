--module(...)
module(..., package.seeall)

mqtt_broker = {
    broker_type = "0", -- "0": mosquitto, "1": aliP2P, "2": aliTSL
    
    domain = "116.62.161.117",
    port = 1883,
    client_id = "",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "HelmetLocator",
    fota_topic = "fota_topic/",

    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

pushTime={
    gpsTime=20,
    heartTime=60,
    scanMode="BT_SCAN",
    scanTime=60,
    instime=30,
    lbsTime=0    -- LBS基站定位上报间隔，默认0=不上报，AT+LBSTIMESET=100# 设置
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
    local oldVal = pushTime[k] or "nil"
    if k == "gpsTime" then
        pushTime.gpsTime = v
        log.info("上报间隔变更", "GPS定位上报", oldVal.."s", "→", v.."s")
        sys.publish("gpspush")      --发送GPS上报消息
    elseif k == "heartTime" then
        pushTime.heartTime = v
        log.info("上报间隔变更", "心跳上报", oldVal.."s", "→", v.."s")
        sys.publish("heartpush")    --发送心跳间隔消息
    elseif k == "scanTime" then
        pushTime.scanTime = v
        log.info("上报间隔变更", "蓝牙/WiFi扫描上报", oldVal.."s", "→", v.."s")
        sys.publish("wifiscan")     --发送wifi或蓝牙上报消息
    elseif k == "lbsTime" then
        pushTime.lbsTime = v
        log.info("上报间隔变更", "LBS基站定位上报", oldVal.."s", "→", v.."s  ("..(v==0 and "已关闭" or "已启用")..")")
        sys.publish("lbspush")      --发送LBS上报间隔消息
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

-- 每 2 秒打印一次 心跳 / GPS / LBS 上报间隔（用户要求实时显示当前配置）
sys.timerLoopStart(function()
    local heart = (pushTime and pushTime.heartTime) or 0
    local gps   = (pushTime and pushTime.gpsTime)   or 0
    local lbs   = (pushTime and pushTime.lbsTime)   or 0
    log.info("上报间隔", string.format("心跳:%ds | GPS定位:%ds | LBS基站:%ds%s",
        heart,
        gps,
        lbs,
        (lbs == 0 and " (已关闭)" or "")
    ))
end, 2000)

-- 每 2 秒打印一次 佩戴状态 + 运动状态（用户要求：佩戴状态独立周期显示）
--  0 = 未佩戴   1 = 已佩戴
--  状态值直接读跨模块共享的全局表 _G.helmet_status（keybord set_wearing / imu set_motion_state 每次变更都会实时写）
sys.timerLoopStart(function()
    local motion_txt, wear_txt = "未初始化", "未初始化"
    local wear_bit, motion_bit = -1, -1
    if _G.helmet_status then
        motion_bit = _G.helmet_status.motion and tonumber(_G.helmet_status.motion) or -1
        wear_bit   = _G.helmet_status.wear   and tonumber(_G.helmet_status.wear)   or -1
        if motion_bit == 0 then motion_txt = "静止(0)"
        elseif motion_bit == 1 then motion_txt = "运动(1)"
        else motion_txt = "未知("..tostring(motion_bit)..")" end
        if wear_bit == 0 then wear_txt = "未佩戴(0)"
        elseif wear_bit == 1 then wear_txt = "已佩戴(1)"
        else wear_txt = "未知("..tostring(wear_bit)..")" end
    end
    log.info("佩戴状态", string.format("佩戴: %-10s | 运动: %-10s", wear_txt, motion_txt))
end, 2000)

return {
    mqtt_broker = mqtt_broker,
    pushTime=pushTime,
    saveMqttBroker=saveMqttBroker,
    savePushTime=savePushTime,
    getMqttBroker=getMqttBroker
}