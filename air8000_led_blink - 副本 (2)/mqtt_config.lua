--[[
@module  mqtt_config
@summary MQTT配置模块
@version 1.0
@date    2025.11.21
]]

-- MQTT服务器配置
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local user_name = "9linked"
local password = "9linked!@Ksp"

-- 上报主题（与安全头盔项目保持一致）
local pub_topic = "SafetyHelmet"

local mqttc = nil
local mqtt_status = false
local device_id = nil

-- 初始化MQTT连接
local function mqtt_init()
    log.info("MQTT", "初始化MQTT...")
    
    -- 获取设备ID
    if mobile then
        device_id = mobile.imei()
    else
        device_id = mcu.unique_id():toHex()
    end
    
    log.info("MQTT", "设备ID:", device_id)
    
    -- 创建MQTT客户端
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl)
    mqttc:auth(device_id, user_name, password)
    mqttc:autoreconn(true, 3000)
    
    mqttc:on(function(mqtt_client, event, data, payload)
        if event == "conack" then
            log.info("MQTT", "连接成功")
            mqtt_status = true
            sys.publish("mqtt_conack")
        elseif event == "recv" then
            log.info("MQTT", "收到消息:", data, #payload)
        elseif event == "sent" then
            -- log.info("MQTT", "发送成功", data)
        end
    end)
    
    mqttc:connect()
end

-- 发送磁力计数据
local function send_mag_data(x, y, z, mag)
    if not mqtt_status or not mqttc then
        log.warn("MQTT", "未连接，跳过发送")
        return false
    end
    
    local data = {
        device_id = device_id,
        timestamp = os.time(),
        sensor_type = "magnetometer",
        x = x,
        y = y,
        z = z,
        magnitude = mag
    }
    
    local json_data = json.encode(data)
    log.info("MQTT", "上报数据:", json_data)
    
    mqttc:publish(pub_topic, json_data, 1)
    return true
end

-- 判断MQTT是否已连接
-- @return boolean true=已连接可发布
local function is_ready()
    return mqtt_status and mqttc ~= nil
end

-- 向指定主题发布一条消息
-- @param topic 主题
-- @param payload 消息内容
-- @param qos QoS等级，默认1
-- @return boolean true=已提交发布，false=未连接或发布失败
local function publish(topic, payload, qos)
    if not is_ready() then
        log.warn("MQTT", "未连接，跳过发布", topic)
        return false
    end

    local ok = mqttc:publish(topic, payload, qos or 1)
    if ok then
        log.info("MQTT", "发布成功", topic, payload)
        return true
    end

    log.warn("MQTT", "发布失败", topic)
    return false
end

-- 等待联网
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    log.info("MQTT", "网络已就绪")
    mqtt_init()
end)

return {
    send_mag_data = send_mag_data,
    publish = publish,
    is_ready = is_ready,
    topic = pub_topic,
}