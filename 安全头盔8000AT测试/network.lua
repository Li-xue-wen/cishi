--[[
@module network
@summary 4G网络与MQTT管理模块
@version 2.4
@date 2026.05.09
@description
负责4G网络状态管理和MQTT连接生命周期。
与业务逻辑解耦，向上层提供：
- 网络状态查询
- MQTT连接状态查询
- 消息发布接口
- 消息回调注册
]]

-- 引入配置模块
local config = require("config")
-- 引入协议模块（用于解析服务器指令）
local protocol = require("protocol")

local _M = {}

-- 网络状态变量（模块内部使用）
local net_connected = false
local local_ip = nil
local mqttc = nil
local mqtt_status = false
local g_msg_count = 0

-- MQTT回调函数（由外部注册）
local mqtt_callback = nil

--[[
功能：获取网络连接状态
返回值：true表示已连接，false表示未连接
]]
function _M.is_net_connected()
    return net_connected
end

--[[
功能：获取本地IP地址
返回值：IP地址字符串，未连接时返回nil
]]
function _M.get_local_ip()
    return local_ip
end

--[[
功能：获取MQTT连接状态
返回值：true表示已连接，false表示未连接
]]
function _M.is_mqtt_connected()
    return mqtt_status
end

--[[
功能：获取累计发送消息数
返回值：已发送的消息数量
]]
function _M.get_msg_count()
    return g_msg_count
end

--[[
功能：注册MQTT消息回调
参数：
  callback(topic, payload): 收到消息时的回调函数
    - topic: 消息主题
    - payload: 消息内容
说明：用于外部模块处理服务器下发的指令
]]
function _M.on_mqtt_message(callback)
    mqtt_callback = callback
end

--[[
功能：通过MQTT发送数据
参数：
  topic: 消息主题
  data: 消息内容
  qos: 服务质量等级（默认1）
返回值：发送成功返回true
说明：将数据放入发送队列，不阻塞等待发送结果
]]
function _M.publish(topic, data, qos)
    qos = qos or 1
    sys.publish("mqtt_pub", topic, data, qos)
    return true
end

--[[
功能：IP就绪事件处理（系统回调）
触发时机：4G模块成功获取IP地址时
参数：
  ip: 获取到的IP地址
  adapter: 网络适配器标识（socket.LWIP_GP=4G）
]]
local function on_ip_ready(ip, adapter)
    if adapter == socket.LWIP_GP then
        net_connected = true
        local_ip = ip
        log.info("Network", "IP就绪", ip)
    end
end

--[[
功能：IP丢失事件处理（系统回调）
触发时机：4G网络断开或信号丢失时
]]
local function on_ip_lose(adapter)
    if adapter == socket.LWIP_GP then
        net_connected = false
        local_ip = nil
        log.warn("Network", "IP丢失")
    end
end

--[[
功能：MQTT事件处理（系统回调）
触发时机：MQTT连接状态变化时
event类型：
  - conack: 连接确认
  - suback: 订阅确认
  - recv: 收到消息
  - sent: 消息发送成功
  - disconnect: 连接断开
]]
local function on_mqtt_event(mqtt_client, event, data, payload)
    log.info("MQTT", "事件", event, data or "", payload or "")

    if event == "conack" then
        -- 服务器返回连接确认
        mqtt_status = true
        mqtt_client:subscribe(config.MQTT_SUB_TOPIC)
        log.info("MQTT", "连接成功，已订阅:", config.MQTT_SUB_TOPIC)
        sys.publish("mqtt_conack")

    elseif event == "suback" then
        log.info("MQTT", "订阅成功")

    elseif event == "recv" then
        -- 收到服务器下发消息
        log.info("MQTT", "收到消息", "主题:", data, "内容:", payload)
        if payload and type(payload) == "string" then
            -- 解析指令
            local cmd_result = protocol.parse_command(payload)
            if cmd_result.success then
                if cmd_result.type == "gps_interval" then
                    config.set_gps_interval(cmd_result.value)
                    log.info("MQTT", "设置GPS间隔", cmd_result.value, "秒")
                    -- 保存配置到文件
                    config.save_report_config()
                elseif cmd_result.type == "lbs_interval" then
                    config.set_lbs_interval(cmd_result.value)
                    log.info("MQTT", "设置LBS间隔", cmd_result.value, "秒")
                    -- 保存配置到文件
                    config.save_report_config()
                end
            end
            -- 触发外部回调
            if mqtt_callback then
                mqtt_callback(data, payload)
            end
        end

    elseif event == "sent" then
        log.info("MQTT", "消息发送成功")

    elseif event == "disconnect" then
        mqtt_status = false
        log.warn("MQTT", "连接断开")
    end
end

--[[
功能：建立MQTT连接
说明：
  1. 关闭旧连接
  2. 创建新的MQTT客户端
  3. 配置认证和自动重连
  4. 等待连接确认
  5. 进入消息循环
]]
function _M.connect_mqtt()
    -- 关闭已存在的连接
    if mqttc ~= nil and mqtt_status then
        sys.publish("mqtt_pub", "close")
    end

    -- 使用IMEI作为客户端ID和订阅主题
    local imei = mobile.imei() or "air780egh_test"
    config.MQTT_SUB_TOPIC = imei

    log.info("MQTT", "配置", "发布主题:", config.MQTT_PUB_TOPIC, "订阅主题:", config.MQTT_SUB_TOPIC)

    -- 创建MQTT客户端
    mqttc = mqtt.create(nil, config.MQTT_HOST, config.MQTT_PORT, config.MQTT_IS_SSL)
    if not mqttc then
        log.error("MQTT", "创建客户端失败")
        return false
    end

    -- 配置认证
    mqttc:auth(config.MQTT_CLIENT_ID, config.MQTT_USERNAME, config.MQTT_PASSWORD)
    -- 配置自动重连
    mqttc:autoreconn(true, config.MQTT_RECONNECT_INTERVAL)
    -- 设置事件回调
    mqttc:on(on_mqtt_event)

    -- 发起连接
    mqttc:connect()
    local ok = sys.waitUntil("mqtt_conack", config.MQTT_CONACK_TIMEOUT)
    if not ok then
        log.warn("MQTT", "连接超时")
        return false
    end

    -- 消息循环
    while true do
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", config.MQTT_MSG_TIMEOUT)
        if ret then
            if topic == "close" then break end
            if mqttc and mqtt_status then
                local recQos = mqttc:publish(topic, data, qos or 1)
                if recQos then
                    g_msg_count = g_msg_count + 1
                end
            end
        end
    end

    -- 清理
    mqtt_status = false
    if mqttc then
        mqttc:close()
        mqttc = nil
    end

    return true
end

--[[
功能：初始化网络模块
说明：订阅网络事件，启动MQTT连接管理任务
]]
function _M.init()
    -- 订阅网络事件
    sys.subscribe("IP_READY", on_ip_ready)
    sys.subscribe("IP_LOSE", on_ip_lose)

    -- 启动MQTT连接管理任务
    sys.taskInit(function()
        sys.waitUntil("IP_READY")
        sys.wait(2000)
        while true do
            _M.connect_mqtt()
            log.info("MQTT", "连接断开，3秒后重连...")
            sys.wait(3000)
        end
    end)
end

return _M
