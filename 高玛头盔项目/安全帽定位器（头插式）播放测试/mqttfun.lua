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
local pub_topic = "HelmetLocator"
--订阅消息主题
local sub_topic = ""
local sub_topic_voice_cmd = ""
local sub_topic_voice = ""
local fota_topic = "fota_topic/"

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
        if event == "conack" then
            log.info("mqtt", "event", "conack")
            mqtt_status = true
            -- 联上了
            --mqtt_client:subscribe(sub_topic)--单主题订阅
            log.debug("mqtt","topic",sub_topic)
            mqtt_client:subscribe({[sub_topic]=0,[fota_topic]=0})--多主题订阅
            
            sys.publish("mqtt_conack")
        elseif event == "recv" then
            -- 只打印长度，不打印完整payload
            log.info("mqtt", "downlink", "topic", data, "payload_len", #payload)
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
    sys.publish("power_en",1,1)
    sys.wait(2000)
    uart.write(_G.uartid, "AT+BLEMODE=1\r\n")
    -- scanCommand="AT+BLESCAN\r\n"
    -- scanId = sys.timerLoopStart(function()
    --         log.debug("wifiscan", "发送扫描命令："..scanCommand)
    --         uart.write(_G.uartid, scanCommand)
    --     end, 24 * 1000)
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
    -- 只打印数据长度，不打印完整payload（避免冗长）
    log.info("mqtt_payload", "数据长度", #payload, "topic", topic)
    
    if topic==sub_topic then
        -- 先检查是否为JSON格式的消息
        if payload:find("{") then
            local ok, msg = pcall(json.decode, payload)
            if ok then
                -- 处理语音文字播报
                if msg.text then
                    log.info("语音指令", "收到:", msg.text)
                    audio.vol(MULTIMEDIA_ID, 60)
                    app.audio_play(msg.text)
                    return
                end
                
                -- 处理下发录音播放
                if msg.type == "play_audio" and msg.data then
                    log.info("下发录音", "收到，数据长度:", #msg.data, "字节")
                    playDownloadedAudio(msg.data)
                    return
                end
            end
        end
        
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
                if v>=0 and v<=300 then
                    system_cfg.savePushTime("gpsTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "HEARTTIMESET" then    --心跳报上报时间设置
                local v = tonumber(datastr)
                if v >= 0 and v <=3000 then
                    system_cfg.savePushTime("heartTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "SCANTIMESET" then
                -- 设置 wifi扫描间隔时间
                local v=tonumber(datastr)
                if v>=0 and v<=300 then
                    system_cfg.savePushTime("scanTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            end

        else
            -- protocols.pushReplyMsg(command,5)
            print("No match found")
        end
    elseif topic==fota_topic then
        sys.publish("fota_url",payload)
        ----sys.publish("ptt_start")
    end

end)

--发送数据可调用  sys.publish("mqtt_pub", pub_topic, data)

-- 录音上报函数（分段发送）
function pushAudioData(file_path)
    -- 读取录音文件
    local file = io.open(file_path, "rb")
    if not file then
        log.error("录音上传", "无法打开录音文件:", file_path)
        return false
    end
    
    local audio_data = file:read("*a")
    file:close()
    
    if not audio_data or #audio_data == 0 then
        log.error("录音上传", "录音文件为空")
        return false
    end
    
    log.info("录音上传", "录音数据大小:", #audio_data, "字节")
    
    -- Base64编码
    local base64_data = crypto and crypto.base64_encode and crypto.base64_encode(audio_data)
    if not base64_data then
        log.error("录音上传", "Base64编码失败")
        return false
    end
    
    -- 分段参数
    local chunk_size = 1000  -- 每段1000字节
    local total_chunks = math.ceil(#base64_data / chunk_size)
    local current_chunk = 0
    
    log.info("录音上传", "分段发送，总段数:", total_chunks)
    
    -- 分段发送
    for i = 1, #base64_data, chunk_size do
        current_chunk = current_chunk + 1
        local chunk_data = base64_data:sub(i, i + chunk_size - 1)
        
        -- 构建分段消息
        local chunk_msg = {
            type = "audio_chunk",
            device_id = device_id or "unknown",
            timestamp = os.time(),
            format = "amr-nb",
           -- duration = 5,
            chunk_index = current_chunk,
            total_chunks = total_chunks,
            data = chunk_data
        }
        
        -- 转换为JSON
        local json_data = json.encode(chunk_msg)
        log.info("录音上传", "发送段", current_chunk, "/", total_chunks, "大小:", #json_data, "字节")
        
        -- 发送到MQTT
        if mqttc and mqttc.publish then
            mqttc:publish("HelmetLocator/audio", json_data, 1)
        else
            log.error("录音上传", "MQTT客户端不可用")
            return false
        end
    end
    
    log.info("录音上传", "分段发送完成")
    return true
end

-- 播放下发录音函数
function playDownloadedAudio(base64_data)
    log.info("下发录音", "数据大小:", #base64_data, "字节")
    
    -- Base64解码
    local audio_data = crypto and crypto.base64_decode and crypto.base64_decode(base64_data)
    if not audio_data or #audio_data == 0 then
        log.error("下发录音", "Base64解码失败或数据为空")
        return false
    end
    
    log.info("下发录音", "解码后大小:", #audio_data, "字节")
    
    -- 保存到临时文件
    local file = io.open("/ram/download_audio.amr", "wb")
    if not file then
        log.error("下发录音", "无法创建临时文件")
        return false
    end
    
    file:write(audio_data)
    file:close()
    log.info("下发录音", "已保存到 /ram/download_audio.amr")
    
    -- 设置音量为60
    audio.vol(MULTIMEDIA_ID, 60)
    
    -- 播放音频
    exaudio.play_start({
        type = 0,
        content = "/ram/download_audio.amr",
        cbfnc = function(event)
            if event == exaudio.PLAY_DONE then
                log.info("下发录音", "播放完成")
            else
                log.error("下发录音", "播放失败，事件:", event)
            end
        end
    })
    
    return true
end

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
    sub_topic_voice_cmd=sub_topic_voice_cmd,
    pushAudioData=pushAudioData,
    playDownloadedAudio=playDownloadedAudio
}
