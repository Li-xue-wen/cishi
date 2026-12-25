--[[
PSM+ 超低功耗（pm.power(pm.WORK_MODE, 3)）

特点：
    CPU 停止 + RAM 掉电，功耗最低（µA 级）；唤醒后脚本从头执行，
    等价于一次重启，MQTT 断开重连。

每轮流程：
    开机/唤醒
      -> 等 4G 联网成功
      -> 等 MQTT 连上
      -> 有网立即上报一次心跳
      -> 开 GPS，等定位（最多 GPS_WAIT_SEC 秒）
      -> 定位成功上报一次位置
      -> 再上报一次心跳
      -> 关 GPS、关硬狗
      -> 配置底层定时器唤醒
      -> 进飞行模式
      -> pm.power(pm.WORK_MODE, 3) 进入 PSM+
      -> 定时器到期唤醒 -> 重新开机执行同一套流程

参数：
    SLEEP_SEC     每次休眠时长，默认 600 秒（10 分钟）
    GPS_WAIT_SEC  每次等定位最长时间，默认 120 秒（2 分钟）

注意：
    - dtimer id 0/1 最大 2.5 小时，id >= 2 最大 740 小时，这里用 id 2
    - 进入 PSM+ 前必须进飞行模式，否则网络波动会把设备意外唤醒
]]

local SLEEP_SEC    = 600     -- 休眠 10 分钟
local GPS_WAIT_SEC = 120     -- 等定位最长 2 分钟
local IP_WAIT_MS   = 60000    -- 等 4G 联网超时（毫秒）
local MQTT_WAIT_MS = 30000   -- 等 MQTT 连接超时（毫秒）

_G.lp_sleeping = false
_G.lp_dog_off  = false

-- 已就绪立刻返回 true，否则等事件（带超时）
-- 必须先查状态再等事件：IP_READY、mqtt_conack 都只发布一次，
-- 错过之后再 waitUntil 必定超时（唤醒后网络早已就绪）
local function wait_net(ms)
    if socket.adapter() ~= nil then return true end
    return sys.waitUntil("IP_READY", ms)
end

local function wait_mqtt(ms)
    if type(mqtt_connected) == "function" and mqtt_connected() then return true end
    return sys.waitUntil("mqtt_conack", ms)
end

-- 定位成功后由 gnss.lua 的 mode2_cb 自动通过 protocols.pushGpsData 上报

-- 进入 PSM+ 并休眠；正常情况不会返回（唤醒后是重启，RAM 全部丢失）
local function enter_psm_plus()
    log.info("PSM", "准备进入 PSM+，休眠", SLEEP_SEC, "秒")

    _G.lp_sleeping = true

    -- 1、关 GPS（断电，GNSS 是最耗电外设）
    if exgnss and exgnss.close_all then
        exgnss.close_all()
    end

    -- 1.5、关指示灯（绿灯=GPIO20，红灯=GPIO25，低电平点亮，置高电平关闭）
    gpio.setup(20, 1, gpio.PULLUP)
    gpio.setup(25, 1, gpio.PULLUP)

    -- 2、关硬狗：休眠期间 CPU 停止，无法喂狗
    if wdt and wdt.close then
        _G.lp_dog_off = wdt.close()
        log.info("PSM", "关闭硬狗", _G.lp_dog_off)
    end

    -- 3、唤醒源：底层定时器（休眠中依然计时，只触发一次）
    -- id >= 2 最大 740 小时，600 秒远低于上限
    pm.dtimerStart(2, SLEEP_SEC * 1000)

    -- 4、进飞行模式，避免网络波动导致意外唤醒
    mobile.flymode(0, true)
    sys.wait(500)

    -- 进休眠前自查一次：能否休眠 / 最低可休眠级别（被 USB 等外设挡住时会体现在这里）
    local can_sleep, level = pm.check()
    log.info("PSM", "能否休眠", can_sleep, "最低休眠级别", level, "（插着USB时通常进不去）")

    -- 进入 PSM+：单次失败不立刻重启（重启会被误认为"自己唤醒"），重试几次再兜底
    local max_try = 3
    for i = 1, max_try do
        log.info("PSM", "进入 PSM+，第", i, "/", max_try, "次")
        local ok = pm.power(pm.WORK_MODE, 3)
        log.info("PSM", "pm.power(WORK_MODE,3) 返回", ok)
        sys.wait(10000)
        -- 能跑到这里说明脚本又继续运行了：要么 pm.power 被拒绝，要么睡着后又被唤醒
        log.warn("PSM", "10 秒后脚本仍在运行，PSM+ 未生效")
    end
    log.warn("PSM", "进入 PSM+ 失败，重启复位模块状态")
    rtos.reboot()
end

-- 每轮正常流程：联网 -> 心跳 -> GPS -> 心跳 -> 休眠
local function normal_cycle()
    -- 1、等联网（先查状态再等事件，避免错过 IP_READY 后误判为无网）
    local ip_ok = wait_net(IP_WAIT_MS)
    log.info("PSM", "4G", ip_ok and "联网成功" or "联网超时（无网络/SIM卡异常）")
    if not ip_ok then
        log.info("PSM", "无网络，跳过上报，直接休眠")
        return
    end

    -- 2、等 MQTT 连上
    local mqtt_ok = wait_mqtt(MQTT_WAIT_MS)
    log.info("PSM", "MQTT", mqtt_ok and "已连接" or "未连接")
    if not mqtt_ok then
        log.info("PSM", "MQTT 未连接，直接休眠")
        return
    end

    -- 3、有网先上报一次心跳
    protocols.pushBeatData()
    log.info("PSM", "第一次心跳已上报")

    -- 4、开 GPS，等定位（最多 GPS_WAIT_SEC 秒）
    -- 定位成功后 mode2_cb 会自动通过 protocols.pushGpsData 上报一次
    sys.publish("sys_startGPS", 1)
    local waited = 0
    while waited < GPS_WAIT_SEC and not exgnss.is_fix() do
        sys.wait(1000)
        waited = waited + 1
    end
    log.info("PSM", "等待定位", waited, "秒", "已定位", exgnss.is_fix())

    -- 等 GPS 数据通过 MQTT 发出去
    sys.wait(2000)

    -- 5、再上报一次心跳
    protocols.pushBeatData()
    log.info("PSM", "第二次心跳已上报")
    sys.wait(2000)
end

sys.taskInit(function()
    local r1, r2, r3, r4 = pm.lastReson()
    log.info("PSM", "本次开机原因", r1, r2, r3, r4, "定时器唤醒ID", pm.dtimerWkId())

    -- PSM+ 唤醒会保留飞行模式（lastState 3=深睡眠 4=休眠开机），必须主动退出，
    -- 否则唤醒后不搜网、识别不到 SIM 卡
    if r2 == 3 or r2 == 4 then
        log.info("PSM", "休眠唤醒，退出飞行模式")
        mobile.flymode(0, false)
    end

    while true do
        normal_cycle()
        enter_psm_plus()
    end
end)
