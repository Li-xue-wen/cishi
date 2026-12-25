--[[
@module  ntrip_client
@summary NTRIP客户端模块 - 与千寻位置RTC服务器通信
@version 1.0
@date    2026.08.05
@author  用户
@usage
本文件实现NTRIP客户端，核心业务逻辑为：
1、通过4G网络连接千寻NTRIP服务器；
2、发送NTRIP协议GET请求完成身份认证；
3、接收服务器下发的RTCM差分数据；
4、定期向服务器上报GPGGA坐标数据；
5、断线自动重连；

对外接口：
ntrip_client.start()            -- 启动NTRIP客户端
ntrip_client.send_gga(gga)     -- 发送GPGGA数据到服务器
]]

local ntrip_client = {}
local config = require("rtc_config")
local libnet = require("libnet")

local SERVER_ADDR = config.ntrip.server_addr
local SERVER_PORT = config.ntrip.server_port
local MOUNT_POINT = config.ntrip.mount_point
local USER_NAME = config.ntrip.user_name
local PASSWORD = config.ntrip.password
local GGA_INTERVAL = config.ntrip.ggga_interval
local CONNECT_TIMEOUT = config.ntrip.connect_timeout
local RECONNECT_INTERVAL = config.ntrip.reconnect_interval

local TASK_NAME = "ntrip_client"

-- Socket客户端对象
local socket_client = nil
-- 运行状态
local running = false
-- 握手完成状态
local handshake_done = false
-- 定位是否有效（GPS或LBS任一有效即可）
local positioning_valid = false
-- 最新的GPGGA数据
local last_gga = nil
-- 上次发送GPGGA的时间戳（用于保底）
local last_gga_send_time = 0
-- 数据接收缓冲区（复用，避免重复分配）
local recv_buff = nil

----------------------------------------------------------------------
-- Base64编码（用于NTRIP认证）
----------------------------------------------------------------------
local function base64_encode(data)
    if not data then return "" end
    local base64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local result = {}
    local len = #data
    local i = 1
    while i <= len do
        local a = string.byte(data, i) or 0
        local b = (i + 1 <= len) and string.byte(data, i + 1) or 0
        local c = (i + 2 <= len) and string.byte(data, i + 2) or 0

        local triplet = (a << 16) | (b << 8) | c
        local idx1 = ((triplet >> 18) & 0x3F) + 1
        local idx2 = ((triplet >> 12) & 0x3F) + 1
        local idx3 = ((triplet >> 6) & 0x3F) + 1
        local idx4 = (triplet & 0x3F) + 1

        table.insert(result, base64chars:sub(idx1, idx1))
        table.insert(result, base64chars:sub(idx2, idx2))

        if i + 1 <= len then
            table.insert(result, base64chars:sub(idx3, idx3))
        else
            table.insert(result, "=")
        end

        if i + 2 <= len then
            table.insert(result, base64chars:sub(idx4, idx4))
        else
            table.insert(result, "=")
        end

        i = i + 3
    end
    return table.concat(result)
end

----------------------------------------------------------------------
-- 构建NTRIP GET请求
----------------------------------------------------------------------
local function build_ntrip_request()
    local auth_str = USER_NAME .. ":" .. PASSWORD
    local auth_b64 = base64_encode(auth_str)

    local request = string.format(
        "GET /%s HTTP/1.0\r\n" ..
        "User-Agent: NTRIP LuatOS/1.0\r\n" ..
        "Authorization: Basic %s\r\n" ..
        "\r\n",
        MOUNT_POINT, auth_b64
    )

    log.info("ntrip_client", "NTRIP请求", request:gsub("\r\n", " | "))
    return request
end

----------------------------------------------------------------------
-- 发送GPGGA到NTRIP服务器
----------------------------------------------------------------------
local function send_gga_to_server()
    if not running or not socket_client then
        return
    end

    if not last_gga then
        log.warn("ntrip_client", "暂无GPGGA数据，跳过发送")
        return
    end

    local now = mcu.ticks() or 0
    -- 距离上次发送时间太近，则跳过
    if (now - last_gga_send_time) < GGA_INTERVAL then
        return
    end

    local gga_sentence = last_gga.sentence
    local result, buff_full = libnet.tx(TASK_NAME, 5000, socket_client, gga_sentence .. "\r\n")

    if result then
        last_gga_send_time = now
        log.info("ntrip_client", "GPGGA发送成功", gga_sentence:sub(1, 30) .. "...")
    else
        log.error("ntrip_client", "GPGGA发送失败")
    end
end

----------------------------------------------------------------------
-- 数据接收处理
----------------------------------------------------------------------
local function hex_dump(data, max_len)
    if not data then return "" end
    max_len = max_len or 32
    local hex = ""
    local len = math.min(#data, max_len)
    for i = 1, len do
        hex = hex .. string.format("%02X ", string.byte(data, i))
    end
    if #data > max_len then
        hex = hex .. "..."
    end
    return hex
end

local function process_received_data()
    if not recv_buff then
        recv_buff = zbuff.create(2048)
    end

    local result = socket.rx(socket_client, recv_buff)
    if not result then
        log.error("ntrip_client", "socket.rx错误")
        return false
    end

    local used = recv_buff:used()
    if used > 0 then
        local data = recv_buff:query()

        if not handshake_done then
            -- 握手阶段：检测NTRIP服务器响应
            if data:find("ICY") or data:find("OK") then
                log.info("ntrip_client", "NTRIP握手成功", data:sub(1, 100))
                handshake_done = true
                sys.publish("NTRIP_CONNECTED")
            else
                log.warn("ntrip_client", "NTRIP握手未收到预期响应", data:sub(1, 100))
            end
        else
            -- 握手完成后：接收RTCM差分数据
            log.info("ntrip_client", "收到RTCM数据", used, "字节")
            log.info("ntrip_client", "RTCM HEX:", hex_dump(data, 48))
            sys.publish("RTCM_DATA", data)
        end

        recv_buff:del()
    end

    return true
end

----------------------------------------------------------------------
-- NTRIP客户端主任务
----------------------------------------------------------------------
local function ntrip_main_task()
    local result, ntrip_request

    while true do
        -- 等待4G网络就绪
        while not socket.adapter(socket.dft()) do
            log.warn("ntrip_client", "等待4G网络就绪...")
            sys.waitUntil("IP_READY", 1000)
        end

        -- 等待定位有效（GPS或LBS任一有效）
        while not positioning_valid do
            log.warn("ntrip_client", "等待定位有效（GPS或LBS）...")
            sys.waitUntil("POSITIONING_VALID", 5000)
        end

        log.info("ntrip_client", "定位有效，准备连接NTRIP服务器")

        -- 设置DNS
        socket.setDNS(socket.LWIP_GP, 1, "223.5.5.5")
        socket.setDNS(socket.LWIP_GP, 2, "114.114.114.114")

        -- 创建Socket客户端
        socket_client = socket.create(nil, TASK_NAME)
        if not socket_client then
            log.error("ntrip_client", "socket.create失败")
            goto RECONNECT
        end

        -- 配置Socket客户端
        result = socket.config(socket_client, nil, nil, nil, 300, 10, 3)
        if not result then
            log.error("ntrip_client", "socket.config失败")
            goto RELEASE
        end

        -- 连接NTRIP服务器
        log.info("ntrip_client", "连接NTRIP服务器", SERVER_ADDR, SERVER_PORT)
        result = libnet.connect(TASK_NAME, CONNECT_TIMEOUT, socket_client, SERVER_ADDR, SERVER_PORT)
        if not result then
            log.error("ntrip_client", "连接NTRIP服务器失败")
            goto RELEASE
        end

        log.info("ntrip_client", "连接NTRIP服务器成功")

        -- 发送NTRIP GET请求
        ntrip_request = build_ntrip_request()
        result, _ = libnet.tx(TASK_NAME, 5000, socket_client, ntrip_request)
        if not result then
            log.error("ntrip_client", "NTRIP请求发送失败")
            goto DISCONNECT
        end

        log.info("ntrip_client", "NTRIP请求已发送")

        -- 重置握手状态
        handshake_done = false
        last_gga_send_time = mcu.ticks() or 0

        -- 标记运行状态
        running = true

        -- 主循环：接收数据 + 定时发送GGA
        while running do
            -- 如果定位失效，主动断开连接
            if not positioning_valid then
                log.warn("ntrip_client", "定位失效，断开NTRIP连接")
                sys.publish("NTRIP_DISCONNECTED")
                break
            end

            -- 处理接收数据
            if not process_received_data() then
                log.error("ntrip_client", "数据接收异常")
                break
            end

            -- 定时发送GPGGA（在主任务中调用libnet.tx）
            if last_gga and handshake_done then
                send_gga_to_server()
            end

            -- 阻塞等待事件或超时（1秒超时，用于定时发送GGA）
            result, _, _ = libnet.wait(TASK_NAME, 1000, socket_client)
            if not result then
                log.warn("ntrip_client", "连接异常，准备重连")
                sys.publish("NTRIP_DISCONNECTED")
                break
            end
        end

        -- 清理
        running = false

        ::DISCONNECT::
        if socket_client then
            libnet.close(TASK_NAME, 5000, socket_client)
        end

        ::RELEASE::
        if socket_client then
            socket.release(socket_client)
            socket_client = nil
        end

        -- 重置握手状态和接收缓冲区
        handshake_done = false
        if recv_buff then
            recv_buff:del()
        end

        ::RECONNECT::
        if positioning_valid then
            log.info("ntrip_client", RECONNECT_INTERVAL / 1000, "秒后重连...")
            sys.wait(RECONNECT_INTERVAL)
        end
    end
end

----------------------------------------------------------------------
-- 对外接口
----------------------------------------------------------------------

-- 启动NTRIP客户端
function ntrip_client.start()
    log.info("ntrip_client", "启动NTRIP客户端")

    -- 订阅GPGGA数据事件
    -- 收到新GGA时更新缓存，并唤醒主任务发送
    sys.subscribe("GPGGA_READY", function(gga)
        if gga then
            last_gga = gga
            log.info("ntrip_client", "收到新GPGGA数据 source=" .. (gga.source or "unknown"))
            -- 唤醒主任务（如果正在libnet.wait阻塞中）
            sys.sendMsg(TASK_NAME, socket.EVENT, 0)
        end
    end)

    -- 使用sys.taskInitEx启动，libnet要求必须用此方式
    sys.taskInitEx(ntrip_main_task, TASK_NAME, function(msg)
        log.info("ntrip_client", "msg", msg[1], msg[2], msg[3])
    end)
end

-- 设置定位有效性
function ntrip_client.set_positioning_valid(valid)
    if positioning_valid ~= valid then
        positioning_valid = valid
        if valid then
            log.info("ntrip_client", "定位恢复有效")
            sys.publish("POSITIONING_VALID")
        else
            log.warn("ntrip_client", "定位失效")
            sys.publish("POSITIONING_INVALID")
        end
    end
end

-- 主动发送GPGGA数据
function ntrip_client.send_gga(gga)
    if gga then
        last_gga = gga
    end
end

return ntrip_client
