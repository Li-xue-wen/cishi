local M = {}

M.mqtt_broker = {
    broker_type = "0",
    domain = "116.62.161.117",
    port = 1883,
    client_id = "abc",
    username = "9linked",
    pswd = "9linked!@Ksp",
    pub_topic = "CarLocator",
    fota_topic = "fota_topic/",
    conn_timeout = 30,
    keepalive_interval = 30,
    clean_session = 1,
    qos = 1
}

M.pushTime = {
    gpsTime = 1,
    heartTime = 60
}

_G.key = "3684364135434515"
_G.iv = "6841578526328638"

local function loadConfig()
    if not fskv then
        log.error("fskv", "this demo need fskv")
        return
    end

    fskv.init()
    local savedBroker = fskv.get("mqtt_broker")
    if type(savedBroker) == "table" then
        for k, v in pairs(savedBroker) do
            if M.mqtt_broker[k] ~= nil and k ~= "pub_topic" and k ~= "fota_topic" then
                M.mqtt_broker[k] = v
            end
        end
    end

    local savedTime = fskv.get("pushTime")
    if type(savedTime) == "table" then
        local gpsTime = tonumber(savedTime.gpsTime)
        local heartTime = tonumber(savedTime.heartTime)
        if gpsTime and gpsTime >= 0 then
            M.pushTime.gpsTime = gpsTime
        end
        if heartTime and heartTime >= 0 then
            M.pushTime.heartTime = heartTime
        end
    end

    log.info("读取fskv参数配置", json.encode(M.pushTime))
    log.info("读取fskv参数配置", json.encode(M.mqtt_broker))
end

-- 保存 GPS 或心跳上报周期，并通知对应任务重建定时器
function M.savePushTime(k, v)
    if k ~= "gpsTime" and k ~= "heartTime" then
        return
    end

    local oldVal = M.pushTime[k]
    M.pushTime[k] = v
    log.info("上报间隔变更", k, tostring(oldVal) .. "s", "→", tostring(v) .. "s")

    if fskv then
        fskv.init()
        fskv.set("pushTime", M.pushTime)
        log.info("保存fskv pushTime", json.encode(M.pushTime))
    else
        log.error("fskv", "this demo need fskv")
    end

    sys.publish(k == "gpsTime" and "gpspush" or "heartpush")
end

loadConfig()

return M
