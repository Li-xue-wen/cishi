--[[
@module  led_blink
@summary 板载网络指示灯状态指示模块
@version 1.2
@date    2026.12.11
@usage
根据外部主机（RV1126 开发板）的 USB 连接状态控制网络指示灯（GPIO21）：
1、RV1126 已连接（USB 网卡 link up）：指示灯持续闪烁
   先亮 500ms，再灭 500ms，一个完整周期 1 秒；
2、RV1126 未连接（USB 网卡 link down）：指示灯常亮。

注意：
不要用 socket.create(socket.LWIP_USB) 去查询 USB 网卡状态。
socket.LWIP_USB 的适配器编号是 16，在本固件里该适配器没有注册协议层，
socket.create(16) 会返回 nil，并持续打印
"network_alloc_ctrl ... adapter index 16 is invalid!" 和 "socket create fail"。
判断主机连接状态使用 netdrv.link(socket.LWIP_USB)：
    返回 true 表示 USB 网卡 link up（主机已连接）；
    返回 false / nil 表示未连接或适配器尚未创建。

本文件没有对外接口，直接在 main.lua 中 require "led_blink" 即可加载运行。
]]

-- 网络指示灯引脚，Air8000A 核心板为 GPIO21
local LED_GPIO = 21

-- 闪烁时的半周期时长，500ms 亮 + 500ms 灭 = 1 秒一次亮灭
local LED_HALF_PERIOD = 500

-- 未连接时的状态检测间隔
local CHECK_INTERVAL = 1000

-- 初始化 GPIO21 为输出，初始电平为高（常亮），等待检测主机连接状态
gpio.setup(LED_GPIO, 1)

-- 判断 RV1126（USB 主机）是否已连接
-- netdrv.link 返回 true 表示 link up；false 表示 link down；nil 表示适配器不存在
local function host_connected()
    if not netdrv or not netdrv.link then
        return false
    end
    return netdrv.link(socket.LWIP_USB) == true
end

local function led_task()
    local level = 1          -- 当前输出电平，1 = 亮，0 = 灭
    local connected = nil    -- 上一次的连接状态，用于只在状态变化时打印日志

    while true do
        local now_connected = host_connected()
        if now_connected ~= connected then
            connected = now_connected
            if connected then
                log.info("led", "RV1126 已连接，指示灯闪烁")
            else
                log.info("led", "RV1126 未连接，指示灯常亮")
            end
        end

        if connected then
            -- 已连接：持续闪烁
            level = (level == 1) and 0 or 1
            gpio.setup(LED_GPIO, level)
            sys.wait(LED_HALF_PERIOD)
        else
            -- 未连接：常亮，并降低检测频率
            gpio.setup(LED_GPIO, 1)
            sys.wait(CHECK_INTERVAL)
        end
    end
end

sys.taskInit(led_task)
