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
    gpsTime=60,
    heartTime=60,
    scanMode="WIFI_SCAN",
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
        log.info("上报间隔变更", "蓝牙/WiFi扫描上报(共用间隔)", oldVal.."s", "→", v.."s", v==0 and "(已关闭)" or "")
        sys.publish("wifiscan")     --发送wifi或蓝牙上报消息  → 重启扫描定时器
    elseif k == "scanMode" then
        -- ============================================================
        -- 扫描模式（Ai-WB2-13 同时只能一个模式：WiFi 或 蓝牙）
        --   兼容下发值：
        --     "WIFI" / "1" / "WIFI_SCAN"  →  WIFI_SCAN （AT+WSCAN）
        --     "BT" / "BLE" / "2" / "BT_SCAN" → BT_SCAN （AT+BLESCAN）
        --   非法值：直接拒绝保存，返回原 scanMode
        -- ============================================================
        local raw = tostring(v or ""):upper()
        local std = nil
        if raw == "WIFI" or raw == "WIFI_SCAN" or raw == "1" then
            std = "WIFI_SCAN"
        elseif raw == "BT" or raw == "BLE" or raw == "BT_SCAN" or raw == "2" then
            std = "BT_SCAN"
        end
        if not std then
            log.warn("上报间隔变更", "扫描模式scanMode非法参数:", tostring(v), "，拒绝修改，保持:", oldVal)
            return   -- 拒绝保存，不写 fskv，不发事件
        end
        pushTime.scanMode = std
        log.info("上报间隔变更", "扫描模式scanMode", tostring(oldVal), "→", std)
        sys.publish("wifiscan")     --发送wifi或蓝牙上报消息  → 立刻重启扫描定时器（换模式/换命令）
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
        -- ★ 不强制切换扫描模式：完全根据 AT 下发改 + fskv 掉电保存 + 上电读取
        --   只有第一次烧录 fskv 为空时，才用 pushTime 里的默认值（默认 BT_SCAN）
        --   之后下发 AT+SCANMODESET=WIFI# 或 AT+SCANMODESET=BT# 会立刻写回 fskv，下次开机读出来就是新值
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

-- 每 2 秒打印一次 心跳 / GPS / LBS / 扫描(WiFi或蓝牙) 上报间隔（用户要求：scanTime/scanMode 也要实时显示）
sys.timerLoopStart(function()
    local heart = (pushTime and pushTime.heartTime) or 0
    local gps   = (pushTime and pushTime.gpsTime)   or 0
    local lbs   = (pushTime and pushTime.lbsTime)   or 0
    local scan  = (pushTime and pushTime.scanTime)  or 0
    local mode  = tostring((pushTime and pushTime.scanMode) or "BT_SCAN"):upper()
    -- 模式中文简称（日志更短）
    local mode_cn = "蓝牙"
    if mode == "WIFI_SCAN" or mode == "WIFI" or mode == "1" then
        mode_cn = "WiFi"
    end
    log.info("上报间隔", string.format("心跳:%ds | GPS定位:%ds | LBS基站:%ds%s | 扫描(%s):%ds%s",
        heart,
        gps,
        lbs,
        (lbs == 0 and " (已关闭)" or ""),
        mode_cn,
        scan,
        (scan == 0 and " (已关闭)" or "")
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