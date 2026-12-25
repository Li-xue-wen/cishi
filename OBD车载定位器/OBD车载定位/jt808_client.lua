local libnet = require "libnet"
local prot = require "jt808_prot"
local config = require "system_cfg"

local M = {}
local TASK_NAME = "JT808_TASK"
local AUTH_KEY = "bd_auth_code"
local MAX_QUEUE = 32
local MAX_RX_CACHE = 65536
local HANDSHAKE_TIMEOUT = 5
local HANDSHAKE_MAX_RETRY = 2

local state = "WAIT_CONFIG"
local started = false
local online = false
local send_seq = 0
local device_id = nil
local auth_code = nil
local tx_queue = {}
local rx_cache = ""
local handshake_frame = nil
local handshake_seq = nil
local handshake_ticks = 0
local handshake_retries = 0
local heartbeat_ticks = 0
local disconnect_requested = false

local tx_buff = zbuff.create(2048)
local rx_buff = zbuff.create(2048)

local function next_seq()
    local current = send_seq
    send_seq = prot.next_seq(send_seq)
    return current
end

local function enqueue(frame, msg_id, msg_seq)
    if not frame then return false end
    if #tx_queue >= MAX_QUEUE then
        log.warn("jt808", "发送队列已满", msg_id, msg_seq)
        return false
    end
    tx_queue[#tx_queue + 1] = {frame = frame, msg_id = msg_id, msg_seq = msg_seq}
    return true
end

local function encode_and_enqueue(encoder, msg_id, ...)
    local frame, err = encoder(...)
    if not frame then
        log.warn("jt808", "编码失败", string.format("%04X", msg_id), err)
        return false, err
    end
    local msg_seq = select(select("#", ...), ...)
    return enqueue(frame, msg_id, msg_seq)
end

local function send_heartbeat()
    local seq = next_seq()
    return encode_and_enqueue(prot.encode_heartbeat, 0x0002, device_id, seq)
end

local function start_handshake(frame, msg_id, seq)
    if not frame then return false end
    handshake_frame = frame
    handshake_seq = seq
    handshake_ticks = 0
    handshake_retries = 0
    return enqueue(frame, msg_id, seq)
end

local function send_register()
    state = "REGISTERING"
    local seq = next_seq()
    local frame, err = prot.encode_register(device_id, seq)
    if not frame then
        log.error("jt808", "注册报文编码失败", err)
        return false
    end
    return start_handshake(frame, 0x0100, seq)
end

local function send_auth()
    if not auth_code then return false end
    state = "AUTHENTICATING"
    local seq = next_seq()
    local frame, err = prot.encode_auth(device_id, auth_code, seq)
    if not frame then
        log.error("jt808", "鉴权报文编码失败", err)
        return false
    end
    return start_handshake(frame, 0x0102, seq)
end

local function begin_handshake()
    if auth_code then
        log.info("jt808", "使用已保存鉴权码登录")
        return send_auth()
    end
    log.info("jt808", "首次连接，开始注册")
    return send_register()
end

local function load_auth()
    if not fskv then return end
    fskv.init()
    local saved = fskv.get(AUTH_KEY)
    if type(saved) == "string" and #saved > 0 then
        auth_code = saved
    end
end

local function save_auth(code)
    auth_code = code
    if fskv then
        fskv.init()
        fskv.set(AUTH_KEY, code)
    end
end

local function clear_auth()
    auth_code = nil
    if fskv then
        fskv.init()
        fskv.set(AUTH_KEY, "")
    end
end

local function handle_register_ack(msg)
    if state ~= "REGISTERING" or msg.ack_seq ~= handshake_seq then
        log.warn("jt808", "忽略不匹配的注册应答")
        return
    end
    if msg.result ~= 0 then
        log.error("jt808", "平台拒绝注册", msg.result)
        disconnect_requested = true
        return
    end
    if type(msg.auth_code) ~= "string" or #msg.auth_code == 0 then
        log.error("jt808", "注册成功但鉴权码为空")
        disconnect_requested = true
        return
    end
    save_auth(msg.auth_code)
    log.info("jt808", "注册成功，开始鉴权")
    if not send_auth() then
        disconnect_requested = true
    end
end

local function handle_platform_ack(msg)
    if state == "AUTHENTICATING" and msg.ack_id == 0x0102 and msg.ack_seq == handshake_seq then
        if msg.result == 0 then
            state = "ONLINE"
            online = true
            handshake_frame = nil
            heartbeat_ticks = 0
            log.info("jt808", "鉴权成功，开始发送心跳和GPS")
            send_heartbeat()
        else
            log.error("jt808", "鉴权失败，下次连接重新注册", msg.result)
            clear_auth()
            disconnect_requested = true
        end
    elseif msg.ack_id == 0x0002 or msg.ack_id == 0x0200 then
        log.debug("jt808", "平台应答", msg.ack_id, msg.ack_seq, msg.result)
    else
        log.warn("jt808", "忽略不匹配的平台应答", msg.ack_id, msg.ack_seq, msg.result)
    end
end

local function handle_message(msg)
    if msg.msg_id == 0x8100 then
        handle_register_ack(msg)
    elseif msg.msg_id == 0x8001 then
        handle_platform_ack(msg)
    end
end

local function process_rx(data)
    rx_cache = rx_cache .. data
    if #rx_cache > MAX_RX_CACHE then
        log.error("jt808", "接收缓存溢出，重新寻找帧头")
        rx_cache = ""
        return
    end

    while #rx_cache > 0 do
        local head = rx_cache:find("\126", 1, true)
        if not head then
            rx_cache = ""
            return
        end
        if head > 1 then rx_cache = rx_cache:sub(head) end
        local tail = rx_cache:find("\126", 2, true)
        if not tail then return end

        local frame = rx_cache:sub(1, tail)
        rx_cache = rx_cache:sub(tail + 1)
        if #frame > 2 then
            local msg, err = prot.decode_frame(frame)
            if msg then
                handle_message(msg)
            else
                log.warn("jt808", "丢弃无效帧", err)
            end
        end
    end
end

local function flush_tx(netc)
    while #tx_queue > 0 do
        local item = table.remove(tx_queue, 1)
        tx_buff:write(item.frame)
        local result, param = libnet.tx(TASK_NAME, 15000, netc, tx_buff)
        tx_buff:del()
        if not result then
            log.warn("jt808", "TCP发送失败", item.msg_id, item.msg_seq, param)
            return false
        end
    end
    return true
end

local function reset_connection()
    online = false
    tx_queue = {}
    rx_cache = ""
    handshake_frame = nil
    handshake_seq = nil
    handshake_ticks = 0
    handshake_retries = 0
    heartbeat_ticks = 0
    disconnect_requested = false
    tx_buff:clear(0)
    rx_buff:clear(0)
end

local function net_cb(msg)
    log.info("jt808", "未处理网络消息", msg[1], msg[2], msg[3], msg[4])
end

local function net_task()
    local valid, err = config.validateJt808()
    if not valid then
        log.error("jt808", "配置不完整，不发起TCP连接", err)
        return
    end

    state = "WAIT_IP_READY"
    sys.waitUntil("IP_READY")
    local imei = mobile.imei()
    if type(imei) ~= "string" or #imei ~= 15 or not imei:match("^%d+$") then
        log.error("jt808", "无法获取15位IMEI，不发起TCP连接")
        return
    end
    device_id = imei:sub(-12)
    load_auth()

    local netc = socket.create(nil, TASK_NAME)
    socket.config(netc, nil, nil, nil)
    while true do
        reset_connection()
        state = "CONNECTING"
        local result = libnet.connect(TASK_NAME, 15000, netc, config.jt808.host, config.jt808.port)
        if result then
            log.info("jt808", "TCP已连接")
            result = begin_handshake()
            while result do
                local rx_ok, rx_param = socket.rx(netc, rx_buff)
                if not rx_ok then
                    log.warn("jt808", "TCP接收失败", rx_param)
                    break
                end
                if rx_buff:used() > 0 then
                    process_rx(rx_buff:toStr(0, rx_buff:used()))
                    rx_buff:del()
                end
                if not flush_tx(netc) or disconnect_requested then break end
                local wait_ok, wait_param = libnet.wait(TASK_NAME, 1000, netc)
                if not wait_ok then
                    log.warn("jt808", "TCP连接已断开", wait_param)
                    break
                end
            end
        else
            log.warn("jt808", "TCP连接失败")
        end

        online = false
        state = "RECONNECT_WAIT"
        libnet.close(TASK_NAME, 5000, netc)
        reset_connection()
        sys.wait(5000)
    end
end

local function manage_connection()
    if (state == "REGISTERING" or state == "AUTHENTICATING") and handshake_frame then
        handshake_ticks = handshake_ticks + 1
        if handshake_ticks >= HANDSHAKE_TIMEOUT then
            handshake_ticks = 0
            if handshake_retries < HANDSHAKE_MAX_RETRY then
                handshake_retries = handshake_retries + 1
                log.warn("jt808", "注册/鉴权超时重试", handshake_seq, handshake_retries)
                enqueue(handshake_frame, state == "REGISTERING" and 0x0100 or 0x0102, handshake_seq)
            else
                log.error("jt808", "注册/鉴权多次超时，准备重连")
                disconnect_requested = true
            end
        end
    end

    if online then
        heartbeat_ticks = heartbeat_ticks + 1
        if heartbeat_ticks >= config.pushTime.heartTime then
            heartbeat_ticks = 0
            send_heartbeat()
        end
    end
end

function M.send_location(location)
    if not online then return false, "offline" end
    local seq = next_seq()
    return encode_and_enqueue(prot.encode_location, 0x0200, location, device_id, seq)
end

function M.is_online()
    return online
end

function M.start()
    if started then return true end
    started = true
    sys.timerLoopStart(manage_connection, 1000)
    sysplus.taskInitEx(net_task, TASK_NAME, net_cb)
    return true
end

M.start()
return M
