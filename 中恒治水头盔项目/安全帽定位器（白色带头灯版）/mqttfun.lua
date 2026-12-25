-- 自动低功耗, 轻休眠模式
-- Air780E支持uart唤醒和网络数据下发唤醒, 但需要断开USB,或者pm.power(pm.USB, false) 但这样也看不到日志了
-- pm.request(pm.LIGHT)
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
local pub_topic = "SafetyHelmet"
--订阅消息主题
local sub_topic = ""
local sub_topic_voice_cmd = ""
local sub_topic_voice = ""

local mqttc = nil
--MQTT连接状态
local mqtt_status=false
local device_id

-- 统一联网函数
sys.taskInit(function()
    device_id = mcu.unique_id():toHex()
    -----------------------------
    -- 统一联网函数, 可自行删减
    ----------------------------
    if mobile then
        -- Air780E/Air600E系列
        --mobile.simid(2) -- 自动切换SIM卡
        -- LED = gpio.setup(27, 0, gpio.PULLUP)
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
    if(system_cfg.mqtt_broker.voice_topic == nil or system_cfg.mqtt_broker.voice_topic == "") then --不设置默认PTT语音频道
        log.info("mqttConect", "无语音主题订阅")
        sub_topic_voice_cmd = ""
        sub_topic_voice =""
        -- system_cfg.mqtt_broker.voice_topic=sub_topic_voice
        -- system_cfg.saveMqttBroker(system_cfg.mqtt_broker)
    else
        sub_topic_voice_cmd = system_cfg.mqtt_broker.voice_topic.."/cmd"
        sub_topic_voice = system_cfg.mqtt_broker.voice_topic
    end

    log.info("mqttConect", "语音主题订阅",sub_topic_voice_cmd,sub_topic_voice)
    -- 打印一下上报(pub)和下发(sub)的topic名称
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
            log.debug("mqtt","topic",sub_topic,sub_topic_voice,sub_topic_voice_cmd)
            if sub_topic_voice== nil or sub_topic_voice == "" then
                mqtt_client:subscribe(sub_topic)
            else 
                mqtt_client:subscribe({[sub_topic]=1,[sub_topic_voice]=1,[sub_topic_voice_cmd]=1})--多主题订阅
            end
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
    while true do
        -- 演示等待其他task发送过来的上报信息
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 300000)
        if ret then
            -- 提供关闭本while循环的途径, 不需要可以注释掉
            if topic == "close" then break end

            local recQos= mqttc:publish(topic, data, qos)
            if recQos ~= nil then
                log.debug("发送MQTT消息",topic)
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

sys.subscribe("mqttpush", function()
    sys.timerStart(mqttConect, 1000)
end)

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
        local pattern = "AT%+(%w+)=(.-)#"
        local command, datastr = payload:match(pattern)
        
        if command and datastr then
            log.debug("mqtt_payload", "command", command, "datastr", datastr)
            if string.find(command,"MQTTSERVERSET")~=nil then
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
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"GPSTIMESET")~=nil then     --设置 GPS上报间隔时间
                local v=tonumber(datastr)
                if v>=0 and v<=300 then
                    system_cfg.savePushTime("gpsTime",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"SCANTIMESET")~=nil then
                -- 设置 wifi扫描间隔时间
                local v=tonumber(datastr)
                if v>=0 and v<=300 then
                    system_cfg.savePushTime("scanTime",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"LED")~=nil then
                local v=tonumber(datastr)
                if  v>=0 and v<=1 then
                    -- 设置 LED 头灯状态
                    -- system_cfg.setHeadLed(datastr)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"FLED")~=nil then
                local v=tonumber(datastr)
                if  v>=0 and v<=4 then
                    -- 设置 爆闪灯状态
                    sys.publish("led_mode", v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"SCANMODESET")~=nil then    --扫描模式切换  WIFI_SCAN  BT_SCAN
                if datastr == "WIFI_SCAN" or datastr == "BT_SCAN" then
                    system_cfg.savePushTime("scanMode",datastr)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"SOUNDRE")~=nil then    --发起录音
                local v = tonumber(datastr)
                if v >= 30 and v <=60 then
                    sys.publish("soundre",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"HEARTTIMESET")~=nil then    --心跳报上报时间设置
                local v = tonumber(datastr)
                if v >= 0 and v <=300 then
                    system_cfg.savePushTime("heartTime",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"LBSTIMESET")~=nil then   --LBS(基站)数据上报时间
                local v = tonumber(datastr)
                if v >= 0 then
                    system_cfg.savePushTime("lbsTime",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"SOS")~=nil then    --SOS回复
                protocols.pushReplyMsg(0)
                --播报发送成功
                sys.publish("sos")
            elseif string.find(command,"INSTIMESET")~=nil then  --惯导上报设置
                local v = tonumber(datastr)
                if v >= 5 and v <= 1000 then
                    system_cfg.savePushTime("instime",v)
                    protocols.pushReplyMsg(0)
                else
                    protocols.pushReplyMsg(5)
                end
            elseif string.find(command,"NOSUBSCRIBE")~=nil then  --取消订阅主题
                system_cfg.mqtt_broker.voice_topic=""
                log.info("mqtt_payload","mqtt_broker 取消订阅", json.encode(system_cfg.mqtt_broker)," ",system_cfg.mqtt_broker.voice_topic)
                system_cfg.saveMqttBroker(system_cfg.mqtt_broker)
                protocols.pushReplyMsg(0)
            elseif string.find(command,"SUBSCRIBE")~=nil then  --订阅主题
                system_cfg.mqtt_broker.voice_topic=datastr
                log.info("mqtt_payload","mqtt_broker 订阅主题", json.encode(system_cfg.mqtt_broker))
                system_cfg.saveMqttBroker(system_cfg.mqtt_broker)
                protocols.pushReplyMsg(0)
            else
                protocols.pushReplyMsg(4)
            end
        else
            protocols.pushReplyMsg(5)
            print("No match found")
        end
    elseif topic==sub_topic_voice then
        if record_status==1 then
            sys.publish("play_voice_data",payload)
        end
    elseif topic==sub_topic_voice_cmd then
        record_status=1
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