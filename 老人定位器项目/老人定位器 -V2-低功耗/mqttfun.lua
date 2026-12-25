--根据自己的服务器修改以下参数
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local client_id = "abc"
local user_name = "9linked"
local password = "9linked!@Ksp"

--0 可发送，1 可接收，2 发送中
record_status=0 

--上报消息主题（仅用于日志打印，实际发布走 system_cfg.mqtt_broker.pub_topic）
local pub_topic = "ElderLocation"
--订阅消息主题
local sub_topic = ""
local sub_topic_voice_cmd = ""
local sub_topic_voice = ""

local mqttc = nil
--MQTT连接状态
local mqtt_status=false
local device_id

--供外部查询当前 MQTT 是否已连接
--不能只靠 sys.waitUntil("mqtt_conack")：该事件只在连上那一刻发一次，
--错过之后再等必然超时（唤醒后网络早已就绪、寻找模式中途重连都会遇到）
function mqtt_is_ready()
    return mqtt_status == true
end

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
            log.info("mqtt", "MQTT 已连接")
            --mqtt_client:subscribe(sub_topic)--单主题订阅
            log.debug("mqtt","topic",sub_topic)
            mqtt_client:subscribe(sub_topic)--单主题订阅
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
        elseif event == "disconnect" then
            -- autoreconn 会自动重连，这里只更新状态并打日志
            mqtt_status = false
            log.warn("mqtt", "MQTT 断开，3 秒后自动重连")
        end
    end)

    -- mqttc自动处理重连, 除非自行关闭
    mqttc:connect()
    -- 这里不能再阻塞等 mqtt_conack：首次连不上会卡死在本函数，
    -- 导致下面的 mqtt_pub 消费循环不运行，重连成功后积压的心跳永远发不出去
    while true do
        -- 演示等待其他task发送过来的上报信息
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 1000*60*3)
        if ret then
            -- 提供关闭本while循环的途径, 不需要可以注释掉
            if topic == "close" then break end

            if data ~= nil then
                if mqtt_status then
                    log.debug("发送MQTT消息",topic)
                    mqttc:publish(topic, data, qos)
                else
                    log.warn("mqtt", "MQTT 未连接，本条上报丢弃", topic)
                end
            else
                log.debug("发送MQTT消息失败",topic)
            end
        end
        -- 如果没有其他task上报, 可以写个空等待
        --sys.wait(60000000)
    end
    mqtt_status = false
    mqttc:close()
    mqttc = nil
end

-- 心跳、GPS 上报都由 low_power.lua 跟着"开机/唤醒 → 上报 → 休眠"的节奏执行，
-- 这里不再使用周期定时器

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
            elseif command == "SLEEPTIMESET" then    --休眠时长设置，单位：秒（600~7200，即10分钟~2小时）
                local v = tonumber(datastr)
                if v and v >= 600 and v <= 7200 then
                    system_cfg.saveSleepTime(v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "GPSTIMESET" then    --寻找模式GPS上报频率，单位：秒（1~60），如 AT+GPSTIMESET=60#（心跳固定60秒不变）
                local v = tonumber(datastr)
                if v and v >= 1 and v <= 60 then
                    system_cfg.saveFindGpsTime(v)
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "FINDSET" then    --寻找模式开关：1 开启（不休眠，GPS按 GPSTIMESET 间隔上报，心跳固定60秒），0 关闭（常规低功耗）
                local v = tonumber(datastr)
                if v == 0 or v == 1 then
                    -- 先回 EE,0,FINDSET 再把模式切走，避免关闭模式后立刻休眠导致回复发不出去
                    protocols.pushReplyMsg(command,0)
                    lp_set_find_mode(v)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "WHITELISTSET" then    --白名单号码：AT+WHITELISTSET=号码,优先级#（优先级1~3，省略默认1）
                local num, prio = datastr:match("^([^,，]+)[,，](%d+)$")
                num = num or datastr
                prio = tonumber(prio) or 1
                if num and #num > 0 and prio >= 1 and prio <= 3 then
                    system_cfg.saveWhitelist(prio, num)
                    if refresh_whitelist then refresh_whitelist() end
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "WHITELISTDEL" then    --删除白名单号码：AT+WHITELISTDEL=优先级#（优先级1~3）
                local prio = tonumber(datastr)
                if prio and prio >= 1 and prio <= 3 then
                    system_cfg.delWhitelist(prio)
                    if refresh_whitelist then refresh_whitelist() end
                    protocols.pushReplyMsg(command,0)
                else
                    protocols.pushReplyMsg(command,5)
                end
            elseif command == "WHITELISTON" then    --白名单总开关：1 开启（只接白名单号码） 0 关闭（所有来电都接）
                local v = tonumber(datastr)
                if v == 0 or v == 1 then
                    system_cfg.saveWhitelistOn(v)
                    if refresh_whitelist then refresh_whitelist() end
                    protocols.pushReplyMsg(command,0)
                else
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
            else
                protocols.pushReplyMsg(command,4)
            end
        else
            -- protocols.pushReplyMsg(command,5)
            print("No match found")
        end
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
