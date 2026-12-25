--[[
@module  mqtt_report
@summary MQTT上报模块 - 上报GPS/LBS定位数据
@version 1.0
@date    2026.08.07
@author  用户
@usage
本文件实现MQTT客户端连接和定位数据上报功能。
每10秒上报一次当前定位数据（GPS优先，LBS备选）。

对外接口：
mqtt_report.init()           -- 初始化MQTT并启动上报
mqtt_report.get_status()     -- 获取MQTT连接状态
]]

local mqtt_report = {}
local config = require("rtc_config")

local mqttc = nil
local mqtt_status = false
local g_msg_count = 0
local gps_data = nil  -- 缓存最新GPS数据
local lbs_data = nil  -- 缓存最新LBS数据

----------------------------------------------------------------------
-- 获取定位类型名称
----------------------------------------------------------------------
local function get_fix_name(q)
    q = q or 0
    if q == 1 then return "单点"
    elseif q == 2 then return "DGPS"
    elseif q == 4 then return "RTK固定"
    elseif q == 5 then return "RTK浮点"
    else return "未定位"
    end
end

----------------------------------------------------------------------
-- MQTT连接任务
----------------------------------------------------------------------
local function mqtt_connect_task()
    local mqtt_config = config.mqtt
    
    while true do
        -- 等待网络就绪
        while not socket.adapter(socket.dft()) do
            log.warn("mqtt", "等待4G网络就绪...")
            sys.waitUntil("IP_READY", 1000)
        end
        
        sys.wait(2000)  -- 等待网络稳定
        
        -- 使用IMEI作为客户端ID
        local client_id = mobile.imei() or "air8000_test"
        
        log.info("mqtt", "连接MQTT服务器", mqtt_config.host, mqtt_config.port)
        
        -- 创建MQTT客户端
        mqttc = mqtt.create(nil, mqtt_config.host, mqtt_config.port, mqtt_config.issl)
        if not mqttc then
            log.error("mqtt", "创建客户端失败")
            sys.wait(3000)
            goto RECONNECT
        end
        
        -- 设置认证
        mqttc:auth(client_id, mqtt_config.user_name, mqtt_config.password)
        mqttc:autoreconn(true, 3000)
        
        -- 设置事件回调
        mqttc:on(function(client, event, data, payload)
            if event == "conack" then
                mqtt_status = true
                log.info("mqtt", "连接成功")
                sys.publish("mqtt_ready")
            elseif event == "sent" then
                g_msg_count = g_msg_count + 1
            elseif event == "disconnect" then
                mqtt_status = false
                log.warn("mqtt", "连接断开")
            end
        end)
        
        -- 发起连接
        mqttc:connect()
        
        -- 等待连接确认
        sys.waitUntil("mqtt_ready", 15000)
        
        if not mqtt_status then
            log.error("mqtt", "连接超时")
            if mqttc then
                mqttc:close()
                mqttc = nil
            end
            sys.wait(3000)
            goto RECONNECT
        end
        
        -- 消息发送循环
        while mqtt_status and mqttc do
            local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 60000)
            if ret then
                if topic == "close" then break end
                if mqtt_status and mqttc then
                    local ok = mqttc:publish(topic, data, qos or 1)
                    if ok then
                        log.info("mqtt", "发送成功", topic)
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
        
        ::RECONNECT::
        log.info("mqtt", "3秒后重连...")
        sys.wait(3000)
    end
end

----------------------------------------------------------------------
-- 数据上报任务
-- 每10秒上报一次当前定位数据
----------------------------------------------------------------------
local function report_task()
    local mqtt_config = config.mqtt
    
    sys.wait(5000)  -- 等待系统稳定
    
    while true do
        sys.wait(mqtt_config.report_interval)
        
        -- 获取最新定位数据
        local data_to_send = nil
        local source = "none"
        
        -- 优先使用GPS数据
        if gps_data then
            data_to_send = gps_data
            source = "GPS"
        elseif lbs_data then
            data_to_send = lbs_data
            source = "LBS"
        end
        
        if data_to_send and mqtt_status then
            local imei = mobile.imei() or "000000000000000"
            local q = data_to_send.quality or 0
            local qname = get_fix_name(q)
            
            -- 构建JSON格式的上报数据
            local payload = string.format(
                '{"imei":"%s","source":"%s","lat":%.6f,"lon":%.6f,"q":%d,"qname":"%s","sats":%d,"time":%d}',
                imei,
                source,
                data_to_send.lat or 0,
                data_to_send.lon or 0,
                q,
                qname,
                data_to_send.num_sats or 0,
                mcu.ticks() or 0
            )
            
            sys.publish("mqtt_pub", mqtt_config.pub_topic, payload, 1)
            log.info("mqtt", "上报" .. source .. "数据", payload)
        elseif not mqtt_status then
            log.debug("mqtt", "未连接，跳过上报")
        else
            log.debug("mqtt", "无定位数据，跳过上报")
        end
    end
end

----------------------------------------------------------------------
-- 更新定位数据缓存（由rtc_app调用）
----------------------------------------------------------------------
function mqtt_report.update_gps(gga)
    if gga then
        gps_data = gga
    end
end

function mqtt_report.update_lbs(gga)
    if gga then
        lbs_data = gga
    end
end

function mqtt_report.clear_gps()
    gps_data = nil
end

function mqtt_report.clear_lbs()
    lbs_data = nil
end

----------------------------------------------------------------------
-- 获取MQTT状态
----------------------------------------------------------------------
function mqtt_report.get_status()
    return mqtt_status, g_msg_count
end

----------------------------------------------------------------------
-- 对外接口
----------------------------------------------------------------------
function mqtt_report.init()
    log.info("mqtt_report", "初始化MQTT上报模块")
    
    -- 启动MQTT连接任务
    sys.taskInit(mqtt_connect_task)
    
    -- 启动数据上报任务
    sys.taskInit(report_task)
    
    log.info("mqtt_report", "MQTT上报模块已启动")
end

return mqtt_report
