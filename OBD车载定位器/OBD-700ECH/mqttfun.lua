local system_cfg = require("system_cfg")
local protocols = require("protocols")

local mqttc = nil
local mqtt_status = false
local device_id
local sub_topic = ""
local fota_topic = ""
local beatId = nil

sys.taskInit(function()
    device_id = mcu.unique_id():toHex()
    if mobile then
        device_id = mobile.imei()
    else
        log.info("bsp", "本bsp可能未适配网络层, 请查证")
    end
    sys.waitUntil("IP_READY")
    sys.publish("net_ready", device_id)
end)

local function restartHeartbeat()
    if beatId then
        sys.timerStop(beatId)
        beatId = nil
    end
    local interval = system_cfg.pushTime.heartTime or 0
    if interval > 0 then
        beatId = sys.timerLoopStart(protocols.pushBeatData, interval * 1000)
        log.info("心跳上报", "周期:", interval, "秒")
    else
        log.info("心跳上报", "周期为0，停止定时心跳")
    end
end

restartHeartbeat()
sys.subscribe("heartpush", restartHeartbeat)

local function mqttConect()
    if mqttc ~= nil and mqtt_status then
        sys.publish("mqtt_pub", "close")
    end

    sub_topic = device_id
    local broker = system_cfg.mqtt_broker
    fota_topic = broker.fota_topic .. device_id
    log.info("mqtt", "pub", broker.pub_topic)
    log.info("mqtt", "sub", sub_topic)
    log.info("mqtt", "fota_sub", fota_topic)
    mqttc = mqtt.create(nil, broker.domain, broker.port, false, nil)
    mqttc:auth(device_id, broker.username, broker.pswd)
    mqttc:autoreconn(true, 3000)

    mqttc:on(function(mqtt_client, event, data, payload)
        if event == "conack" then
            log.info("mqtt", "event", "conack")
            mqtt_status = true
            mqtt_client:subscribe({[sub_topic] = 0, [fota_topic] = 0})
            sys.publish("mqtt_conack")
        elseif event == "recv" then
            log.info("mqtt", "downlink", "topic", data, "payload_len", #payload)
            sys.publish("mqtt_payload", data, payload)
        end
    end)

    mqttc:connect()
    sys.waitUntil("mqtt_conack")
    protocols.pushBeatData()

    while true do
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 1000 * 60 * 3)
        if ret then
            if topic == "close" then
                break
            end
            if data ~= nil then
                log.debug("发送MQTT消息", topic)
                mqttc:publish(topic, data, qos)
            else
                log.debug("发送MQTT消息失败", topic)
            end
        end
    end

    mqtt_status = false
    mqttc:close()
    mqttc = nil
end

sys.taskInit(function()
    sys.waitUntil("net_ready")
    mqttConect()
end)

sys.subscribe("mqtt_payload", function(topic, payload)
    if topic == fota_topic then
        log.info("mqtt_payload", "接收FOTA升级数据，长度:", #payload)
        sys.publish("fota_url", payload)
        return
    elseif topic ~= sub_topic then
        return
    end

    local downdata = ""
    if #payload > 0 and #payload % 16 == 0 then
        downdata = crypto.cipher_decrypt("AES-128-CBC", "PKCS7", payload, _G.key, _G.iv) or ""
    end

    local command, datastr = downdata:match("AT%+(%w+)=(.-)#")
    if not command or not datastr then
        log.warn("mqtt_payload", "无效AT指令，数据长度:", #payload)
        return
    end

    log.info("mqtt_payload", "command", command, "datastr", datastr)
    local v = tonumber(datastr)

    if command == "GPSTIMESET" then
        if v and v >= 0 and v <= 300 then
            system_cfg.savePushTime("gpsTime", v)
            protocols.pushReplyMsg(command, 0)
        else
            protocols.pushReplyMsg(command, 5)
        end
    elseif command == "HEARTTIMESET" then
        if v and v >= 0 and v <= 3000 then
            system_cfg.savePushTime("heartTime", v)
            protocols.pushReplyMsg(command, 0)
        else
            protocols.pushReplyMsg(command, 5)
        end
    else
        protocols.pushReplyMsg(command, 4)
    end
end)

return {}
