-- SOS 触发：UART2(9600) 接收 STC8G1K08 串口帧
-- 帧格式：0x5A(帧头) + ID1 + ID2 + 0x55(帧尾)，共4字节；中间2字节为数据
-- 收到合法帧触发SOS：三灯快闪、语音播报、MQTT上报SOS,<ID1 ID2>
-- 每次收到格式正确的帧都触发一次；LED报警状态保持1分钟
local SOS_UART_ID = 2
local SOS_UART_BAUD = 9600
local FRAME_HEAD = 0x5A
local FRAME_TAIL = 0x55
local FRAME_LEN = 4

local sos_auto_recover_timer = nil
local rx_buf = ""

-- 触发SOS报警，idStr 为 "XX XX" 格式的ID数据（如 "00 01"）
local function trigger_sos(idStr)
    log.info("SOS", "触发SOS报警，ID:", idStr)
    _G.sos_alarm_active = true

    -- 先立即点亮LED，再启动语音播报和MQTT报警上报
    if _G.led_instant_on then _G.led_instant_on() end
    app.audio_play("SOS报警成功")
    protocols.pushAlarmData(idStr)

    -- 重新触发时重置LED报警恢复定时器
    if sos_auto_recover_timer then
        sys.timerStop(sos_auto_recover_timer)
        sos_auto_recover_timer = nil
    end
    sos_auto_recover_timer = sys.timerStart(function()
        sos_auto_recover_timer = nil
        log.info("SOS", "报警已持续1分钟，自动恢复正常状态")
        _G.sos_alarm_active = false
    end, 60 * 1000)
end

-- UART2 接收回调：拼包、丢弃非法字节重新同步帧头
local function uart_rx_cb(id, len)
    local data = uart.read(id, len)
    if not data or #data == 0 then
        return
    end

    rx_buf = rx_buf .. data
    -- 异常数据持续累积时只保留尾部，避免缓冲区无限增长
    if #rx_buf > 64 then
        rx_buf = rx_buf:sub(-FRAME_LEN)
    end

    while #rx_buf >= FRAME_LEN do
        if rx_buf:byte(1) ~= FRAME_HEAD then
            -- 帧头之前的杂字节全部丢弃
            local pos = rx_buf:find(string.char(FRAME_HEAD), 2, true)
            if pos then
                rx_buf = rx_buf:sub(pos)
            else
                rx_buf = ""
                break
            end
        elseif rx_buf:byte(FRAME_LEN) ~= FRAME_TAIL then
            -- 帧尾不匹配，丢弃当前帧头继续找下一个
            rx_buf = rx_buf:sub(2)
        else
            local id1, id2 = rx_buf:byte(2, 3)
            rx_buf = rx_buf:sub(FRAME_LEN + 1)
            log.info("SOS", "收到串口SOS帧", string.format("5A %02X %02X 55", id1, id2))
            trigger_sos(string.format("%02X %02X", id1, id2))
        end
    end
end

uart.setup(SOS_UART_ID, SOS_UART_BAUD, 8, 1)
uart.on(SOS_UART_ID, "receive", uart_rx_cb)
log.info("SOS", "UART2已初始化", SOS_UART_BAUD, "bps，等待 STC8G1K08 的 5A ID ID 55 帧")
