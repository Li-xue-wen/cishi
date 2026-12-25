--根据自己的服务器修改以下参数
local mqtt_host = "118.178.252.223"
local mqtt_port = 1883
local mqtt_isssl = false
local client_id = "abc"
local user_name = "gm"
local password = "gs@GM.123"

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
    sys.publish("power_en",1,1)
    sys.wait(2000)
    -- Ai-WB2-13 模块不需要 AT+BLEMODE=1 前置设置，直接 AT+WSCAN/AT+BLESCAN 即可扫描
    -- 开机联网后立即上报一次心跳：必须等下面 mqtt_pub 消费循环进入 waitUntil 后再发，
    -- 否则"mqtt_pub"事件无人接收会被丢弃（原代码直接 pushBeatData 导致首次心跳发不出去）
    sys.timerStart(function()
        log.info("mqtt", "开机联网成功，立即上报一次心跳")
        protocols.pushBeatData()
    end, 500)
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
        ----------------------------------------------------------------------
        -- ① 先处理 AES 加密的 AT 指令（优先级最高，匹配到立刻 return，不再走后面的 JSON 分支）
        --    彻底避免 AT+LBSTIMESET=0# 这种明文刚好16字节对齐→加密后随机出现0x7B('{')→被误当成JSON→msg=nil炸VM
        --    前置长度校验：AES-CBC(PKCS7)输出一定是 16 字节整数倍，不满足直接跳过解密（明文JSON/非法包都不会走这里）
        --      → 避免明文 JSON 41字节被送去解密时底层打印 E/crypto mbedtls_cipher_finish fail 0x6280
        ----------------------------------------------------------------------
        local downdata = ""
        if (#payload > 0) and ((#payload % 16) == 0) then
            downdata = crypto.cipher_decrypt("AES-128-CBC", "PKCS7", payload, _G.key, _G.iv) or ""
        end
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
                log.info("mqtt_payload","[AT指令] 收到 GPSTIMESET 设置请求，参数:", datastr)
                if v~=nil and v>=0 and v<=300 then
                    log.info("mqtt_payload","GPSTIMESET 参数合法，GPS上报间隔设置为", v, "秒")
                    system_cfg.savePushTime("gpsTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","GPSTIMESET 参数超出范围0~300或非法:", datastr, "，拒绝修改")
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "HEARTTIMESET" then    --心跳报上报时间设置
                local v = tonumber(datastr)
                log.info("mqtt_payload","[AT指令] 收到 HEARTTIMESET 设置请求，参数:", datastr)
                if v~=nil and v >= 0 and v <=3000 then
                    log.info("mqtt_payload","HEARTTIMESET 参数合法，心跳上报间隔设置为", v, "秒")
                    system_cfg.savePushTime("heartTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","HEARTTIMESET 参数超出范围0~3000或非法:", datastr, "，拒绝修改")
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "SCANTIMESET" then
                -- 设置 wifi扫描间隔时间
                local v=tonumber(datastr)
                log.info("mqtt_payload","[AT指令] 收到 SCANTIMESET 设置请求，参数:", datastr)
                if v~=nil and v>=0 and v<=300 then
                    log.info("mqtt_payload","SCANTIMESET 参数合法，扫描上报间隔设置为", v, "秒")
                    system_cfg.savePushTime("scanTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","SCANTIMESET 参数超出范围0~300或非法:", datastr, "，拒绝修改")
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "SCANMODESET" then
                -- ============================================================
                -- 扫描模式设置（Ai-WB2-13 同时只能一个模式：WiFi 或 蓝牙）
                --   下发示例：
                --     AT+SCANMODESET=WIFI#
                --     AT+SCANMODESET=BT#    (BLE 也可)
                --     AT+SCANMODESET=1#     (1=WIFI  2=BT/BLE)
                --   04/05 两种上报类型共用同一个扫描上报间隔 SCANTIMESET
                -- ============================================================
                local rawArg = tostring(datastr or ""):upper()
                local stdMode = nil
                if rawArg == "WIFI" or rawArg == "1" or rawArg == "WIFI_SCAN" then
                    stdMode = "WIFI_SCAN"
                elseif rawArg == "BT" or rawArg == "BLE" or rawArg == "2" or rawArg == "BT_SCAN" then
                    stdMode = "BT_SCAN"
                end
                log.info("mqtt_payload", string.format(
                    "[AT指令] 收到 SCANMODESET 设置请求，参数:%s 解析标准值=%s",
                    tostring(datastr), tostring(stdMode)))
                if stdMode then
                    -- 参数校验通过 → 持久化 + 重启扫描定时器（savePushTime内部会publish("wifiscan")）
                    system_cfg.savePushTime("scanMode", stdMode)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","SCANMODESET 参数非法，合法值：WIFI/BT/BLE/1/2，实际收到:", datastr)
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "LBSTIMESET" then      -- LBS基站定位上报时间设置 AT+LBSTIMESET=100#  0=不上报
                local v=tonumber(datastr)
                log.info("mqtt_payload","[AT指令] 收到 LBSTIMESET 设置请求，参数:", datastr)
                if type(v)=="number" and v>=0 and v<=300 then
                    log.info("mqtt_payload","LBSTIMESET 参数合法，LBS上报间隔设置为", v, "秒", v==0 and "(关闭上报)" or "(开启上报)")
                    system_cfg.savePushTime("lbsTime",v)
                    protocols.pushReplyMsg(command,0)
                else
                    log.warn("mqtt_payload","LBSTIMESET 参数超出范围0~300或非法:", datastr, "，拒绝修改")
                    protocols.pushReplyMsg(command,5)
                end
            end
            return   -- ★ AT 指令分支处理完立刻返回，不再往下走 JSON 分支
        end

        ----------------------------------------------------------------------
        -- ② 未匹配到 AT 指令时，才尝试明文 JSON（语音播报 / 下发录音播放）
        --    加两层硬防护：
        --      a) 控制字符(0x00~0x08/0x0B/0x0C/0x0E~0x1F/DEL)占比 > 10% → 加密二进制乱码跳过
        --         (0x80~0xFF 的 UTF-8 中文多字节算合法文本，不再被误判成乱码拦截中文语音)
        --      b) pcall ok && type(msg)=="table" → 防 json.decode 某些实现返回 ok=true,msg=nil 时 msg.text 炸 nil
        ----------------------------------------------------------------------
        if payload:find("{") then
            -- a) 快速过滤：
            --    合法JSON(含中文UTF-8)一定是「可打印ASCII」+「换行/制表」+「0x80~0xFF(UTF-8多字节，中文/表情等)」
            --    只有 控制字符(0x00~0x08,0x0B,0x0C,0x0E~0x1F) 和 DEL(0x7F) 才算「二进制乱码特征」
            --    二进制乱码占比 > 10% → 跳过JSON分支
            local n_total, n_control = #payload, 0
            for i = 1, n_total do
                local b = payload:byte(i)
                if (b <= 0x08) or b == 0x0B or b == 0x0C or (b >= 0x0E and b <= 0x1F) or b == 0x7F then
                    n_control = n_control + 1
                end
            end
            if n_total > 0 and (n_control / n_total) > 0.10 then
                log.debug("mqtt_payload", "疑似加密二进制乱码，跳过JSON分支，控制字符占比:",
                          string.format("%.1f%%", 100 * n_control / n_total))
            else
                local ok, msg = pcall(json.decode, payload)
                -- b) 必须是 table 才允许后续 .text / .type 索引（防 nil 炸）
                if ok and type(msg) == "table" then
                    -- 处理语音文字播报
                    if type(msg.text) == "string" and #msg.text > 0 then
                        log.info("语音指令", "收到:", msg.text)
                        audio.vol(MULTIMEDIA_ID, 63)
                        app.audio_play(msg.text)
                        return
                    end

                    -- 处理下发录音播放
                    if msg.type == "play_audio" and type(msg.data) == "string" and #msg.data > 0 then
                        log.info("下发录音", "收到，数据长度:", #msg.data, "字节")
                        playDownloadedAudio(msg.data)
                        return
                    end
                end
            end
        end

        -- 两个分支都没命中（非法数据）
        log.warn("mqtt_payload", "无效 payload（既不是合法AT指令，也不是合法明文JSON），忽略。长度:", #payload)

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
    
    -- 播放音频（改走app统一串行队列，避免和TTS/SOS/关机播报并发抢占导致codec锁死无声音）
    local app = app or require "app"
    local ok, err = pcall(function()
        app.audio_play_file("/ram/download_audio.amr", function(event)
            if event == 1 then   -- exaudio.PLAY_DONE == 1
                log.info("下发录音", "播放完成")
            else
                log.error("下发录音", "播放失败，事件:", event)
            end
        end)
    end)
    if not ok then
        log.error("下发录音", "提交串行播放失败:", err)
        return false
    end
    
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
