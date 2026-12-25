--根据自己的服务器修改以下参数
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local client_id = "abc"
local user_name = "9linked"
local password = "9linked!@Ksp"

--0 可发送，1 可接收，2 发送中
record_status=0 

--上报消息主题
local pub_topic = "UavLocation"
--订阅消息主题
local sub_topic = ""
local sub_topic_voice_cmd = ""
local sub_topic_voice = ""
local fota_topic = "fota_topic/"

local mqttc = nil
--MQTT连接状态
local mqtt_status=false
local device_id

local led = gpio.setup(5,0, gpio.PULLUP)

-- 统一联网函数
sys.taskInit(function()
    device_id = mcu.unique_id():toHex()
    -----------------------------
    -- 统一联网函数, 可自行删减
    ----------------------------
    if mobile then
        device_id = mobile.imei()
    else
        log.info("bsp", "本bsp可能未适配网络层, 请查证")
    end
    -- 默认都等到联网成功
    sys.waitUntil("IP_READY")
    sys.publish("net_ready", device_id)
end)

function mqttConect()
    if mqttc ~=nil and mqtt_status then
        sys.publish("mqtt_pub","close")
    end
    -- 下面的是mqtt的参数均可自行修改
    client_id = device_id
    sub_topic = device_id
    fota_topic = fota_topic..device_id

    -- 打印上报(pub)和下发(sub)的topic名称
    -- 上报: 设备 ---> 服务器
    -- 下发: 设备 <--- 服务器
    -- 可使用mqtt.x等客户端进行调试
    log.info("mqtt", "pub", pub_topic)
    log.info("mqtt", "sub", sub_topic)

    --读取内存中的MQTT服务器信息
    system_cfg.getMqttBroker()
    mqtt_host = system_cfg.mqtt_broker.domain
    mqtt_port = system_cfg.mqtt_broker.port
    user_name = system_cfg.mqtt_broker.username
    password = system_cfg.mqtt_broker.pswd
    log.info("mqtt", "mqtt server", json.encode(system_cfg.mqtt_broker))
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl, ca_file)

    mqttc:auth(client_id,user_name,password) -- client_id必填,其余选填
    -- mqttc:keepalive(240) -- 默认值240s
    mqttc:autoreconn(true, 3000) -- 自动重连机制

    mqttc:on(function(mqtt_client, event, data, payload)
        -- 用户自定义代码
        log.info("mqtt", "event", event, mqtt_client, data, payload)
        if event == "conack" then
            mqtt_status = true
            -- 联上了
            --mqtt_client:subscribe(sub_topic)--单主题订阅
            log.debug("mqtt","topic",sub_topic)
            mqtt_client:subscribe({[sub_topic]=0,[fota_topic]=0})--多主题订阅
            -- led(0)
            -- sys.timerStart(function(a)
            --     led(1)
            --     log.info("设备开机成功！")
            -- end, 2000)
            
            sys.publish("mqtt_conack")
        elseif event == "recv" then
            log.info("mqtt", "downlink", "topic", data, "payload", payload)
            sys.publish("mqtt_payload", data, payload)
        elseif event == "sent" then
            -- log.info("mqtt", "sent", "pkgid", data)
        -- elseif event == "disconnect" then
            -- 非自动重连时,按需重启mqttc
            -- mqtt_client:connect()
        end
    end)

    -- mqttc自动处理重连, 除非自行关闭
    mqttc:connect()
	sys.waitUntil("mqtt_conack")
    protocols.pushBeatData()
    while true do
        -- 演示等待其他task发送过来的上报信息
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 1000*60*3)
        if ret then
            -- 提供关闭本while循环的途径, 不需要可以注释掉
            if topic == "close" then break end

            if data ~= nil then
                log.debug("发送MQTT消息",topic)
                local recQos= mqttc:publish(topic, data, qos)
            else
                log.debug("发送MQTT消息失败",topic,recQos)
            end
        end
        -- 如果没有其他task上报, 可以写个空等待
        --sys.wait(60000000)
    end
    mqtt_status = false
    mqttc:close()
    mqttc = nil
end

local beatId=sys.timerLoopStart(protocols.pushBeatData,system_cfg.pushTime.heartTime*1000)
sys.subscribe("heartpush", function()
    sys.timerStop(beatId)
    log.info("subscribe heartpush","心跳上报",system_cfg.pushTime.heartTime*1000)
    beatId=sys.timerLoopStart(protocols.pushBeatData,system_cfg.pushTime.heartTime*1000)
end)

sys.taskInit(function()
    -- 等待联网
    local ret, device_id = sys.waitUntil("net_ready")
    mqttConect()
end)

sys.subscribe("mqtt_payload", function(topic, payload)
    log.info("mqtt_payload", "mqtt_payload数据长度", #payload,topic,payload)
    
    if topic==sub_topic then

        local downdata = crypto.cipher_decrypt("AES-128-CBC", "PKCS7", payload, _G.key, _G.iv)
        local pattern = "AT%+(%w+)=(.-)#"
        local command, datastr = downdata:match(pattern)
        
        if command and datastr then
            log.debug("mqtt_payload", "command", command, "datastr", datastr)
            if command == "MQTTSERVERSET" then
                --设置 服务器地址AT+MQTTSERVERSET=116.62.161.117,1000#
                local host, port,uname,psd = datastr:match("(%S+),(%d+),(%S+),(%S+)")
                log.debug("mqtt_payload",host, port,uname,psd)
                if host and port then
                    system_cfg.mqtt_broker.domain=host
                    system_cfg.mqtt_broker.port=port
                    if uname then
                        system_cfg.mqtt_broker.username=uname
                    end
                    if psd then
                        system_cfg.mqtt_broker.pswd=psd
                    end
                    log.info("mqtt_payload","mqtt_broker", json.encode(system_cfg.mqtt_broker))
                    system_cfg.saveMqttBroker(system_cfg.mqtt_broker)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "GPSTIMESET" then     --设置 GPS上报间隔时间
                local v=tonumber(datastr)
                if v>=0 and v<=3600 then
                    system_cfg.savePushTime("gpsTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "HEARTTIMESET" then    --心跳报上报时间设置
                local v = tonumber(datastr)
                if v >= 0 and v <=4000 then
                    system_cfg.savePushTime("heartTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "LBSTIMESET" then     --LBS基站定位上报时间设置 AT+LBSTIMESET=100#  0~300秒，0为不上报
                local v=tonumber(datastr)
                if v and v>=0 and v<=300 then
                    log.info("mqtt_payload","LBS上报间隔设置为",v,"秒",v==0 and "(不上报)" or "(上报)")
                    system_cfg.savePushTime("lbsTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","LBSTIMESET参数非法(合法范围0~300):",datastr)
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "StartGPS" then  --设置控制设备是否开启定位
                local state = datastr:match("(%d+)")
                state=tonumber(state)
                if state == 0 or 1 then
                    sys.publish("sys_startGPS",state)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "PetSearch" then  --设置控制设备是否开启蜂鸣寻宠
                local state = datastr:match("(%d+)")
                state=tonumber(state)
                if state == 0 or 1 then
                    sys.publish("PetSearch",state)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            else
                protocols.pushReplyMsg(command,4)
            end
        else
            -- protocols.pushReplyMsg(command,5)
            print("No match found")
        end
    elseif topic==fota_topic then
        sys.publish("fota_url",downdata)
        ----sys.publish("ptt_start")
    end

end)

--发送数据可调用  sys.publish("mqtt_pub", pub_topic, data)

-- function pushMsg(data)
--     local qos = 1 -- QOS0不带puback, QOS1是带puback的
--     if mqttc and mqttc:ready() then
--         local pkgid = mqttc:publish(pub_topic, data .. os.date(), qos)
--         -- local pkgid = mqttc:publish(topic2, data, qos)
--         -- local pkgid = mqttc:publish(topic3, data, qos)
--     end
-- end

return {
    record_status=record_status,
    sub_topic_voice=sub_topic_voice,
    sub_topic_voice_cmd=sub_topic_voice_cmd
}
