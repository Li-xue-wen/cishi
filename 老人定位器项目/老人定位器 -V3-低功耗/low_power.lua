--[[
PSM+ 超低功耗（pm.power(pm.WORK_MODE, 3)）

特点：
    CPU 停止 + RAM 掉电，功耗最低（µA 级）；唤醒后脚本从头开始执行，
    等价于一次重启，MQTT 会断开重连。

每轮流程（常规低功耗模式）：
    开机/唤醒
      → 等 4G 联网成功
      → 等 MQTT 连上
      → 有网立即上报一次心跳
      → 等 GPS 定位（最多 GPS_WAIT_SEC 秒），定位成功上报一次 GPS
      → 关 GPS、关指示灯、关硬狗
      → 配置唤醒源（底层定时器 + GPIO22 按键）
      → 进飞行模式
      → pm.power(pm.WORK_MODE, 3) 进入 PSM+
      → 定时器到期 / 按键唤醒 → 重新开机执行同一套流程

寻找模式（AT+FINDSET=1 开启，=0 关闭；常规模式下触发 SOS 也会自动开启）：
    不进入休眠、一直常醒；GPS 按 AT+GPSTIMESET 间隔（1~60 秒，默认60）上报，
    心跳（及紧跟的31模式帧）固定每 60 秒上报一次
    收到 AT+FINDSET=0 后立刻退出，回到常规低功耗（直接进休眠）

参数：
    SLEEP_SEC     每次休眠时长，默认 600 秒（范围 600~7200），AT+SLEEPTIMESET 可改
    GPS_WAIT_SEC  每次等定位的最长时间（冷启动约 30~60 秒）
    FIND_HEART_MS 寻找模式心跳间隔，固定 60 秒；GPS 间隔由 AT+GPSTIMESET 设置（1~60 秒，默认 60，每轮现取）

注意：
    - dtimer id 0/1 最大 2.5 小时，id >= 2 最大 740 小时，这里用 id 2
    - 进入 PSM+ 前必须进飞行模式，否则网络波动会把设备意外唤醒
    - PSM+ 唤醒后无法执行 Lua 代码，GPIO22 按键只能起到"唤醒"作用
    - 来电响铃/通话中（cc_busy()）不进入休眠，通话结束再睡
]]

-- 每次休眠时长（秒）：默认 600，可用 AT+SLEEPTIMESET 修改（600~7200），进休眠前会重新读取
local SLEEP_SEC    = system_cfg.getSleepTime()
local GPS_WAIT_SEC = 90     -- 等定位最长时长（秒）
local IP_WAIT_MS   = 60000  -- 等 4G 联网超时（毫秒）
local MQTT_WAIT_MS = 30000  -- 等 MQTT 连接超时（毫秒）
-- 寻找模式上报间隔不再固定：每轮用 system_cfg.getFindGpsTime() 现取（AT+GPSTIMESET，1~60 秒）

_G.lp_sleeping = false
_G.lp_dog_off  = false
-- 寻找模式标志：1 开启（常醒，心跳+GPS 每分钟），0 关闭（常规低功耗）
_G.lp_find_mode = system_cfg.getFindMode()

-- 判断当前是否已联网 / MQTT 是否已连上
-- 必须先查状态再等事件：IP_READY、mqtt_conack 都只发布一次，
-- 错过之后再 waitUntil 必定超时（唤醒后网络早已就绪、寻找模式中途重连都会遇到）
local function net_is_ready()
    return socket.adapter() ~= nil
end

local function mqtt_is_ready_now()
    if type(mqtt_is_ready) == "function" then
        return mqtt_is_ready()
    end
    return false
end

-- 已就绪立刻返回 true，否则等事件（带超时）
local function wait_net(ms)
    if net_is_ready() then return true end
    return sys.waitUntil("IP_READY", ms)
end

local function wait_mqtt(ms)
    if mqtt_is_ready_now() then return true end
    return sys.waitUntil("mqtt_conack", ms)
end

-- 供 AT+FINDSET、SOS 调用：切换寻找模式（fskv 持久化 + 通知休眠流程）
function lp_set_find_mode(v)
    v = (v == 1) and 1 or 0
    system_cfg.saveFindMode(v)
    _G.lp_find_mode = v
    log.info("FIND", v == 1 and "开启寻找模式" or "关闭寻找模式")
    if v == 0 then
        -- 延后 2 秒再通知，留时间把 AT 回复(EE,0,FINDSET)发出去，再切回低功耗
        sys.timerStart(function()
            sys.publish("find_mode_off")
        end, 2000)
    end
end

-- 记录进入 PSM+ 的进度（写 fskv，PSM+ 唤醒/重启后仍能读到，用于判断是"没进去"还是"进去了又醒来"）
local function psm_mark(s)
    if fskv then
        fskv.init()
        fskv.set("psm_mark", s)
    end
end

-- 进入 PSM+ 并休眠；正常情况不会返回（唤醒后是重启，RAM 全部丢失）
local function enter_psm_plus()
    -- 寻找模式开启时不能休眠
    if _G.lp_find_mode == 1 then
        log.info("FIND", "寻找模式已开启，取消休眠")
        return
    end

    -- 来电响铃 / 通话中不能休眠（飞行模式 + PSM+ 会直接把通话掐断）
    -- 等通话结束再睡，最多等 30 分钟，避免异常状态一直不睡
    if cc_busy and cc_busy() then
        log.info("PSM", "通话中，暂缓休眠")
        local waited = 0
        while cc_busy() and waited < 1800 do
            sys.wait(3000)
            waited = waited + 3
        end
        log.info("PSM", "通话结束，继续休眠流程，等待", waited, "秒")
        -- 通话刚结束时 VoLTE/IMS 还在释放，立刻进 PSM+ 容易失败，留一点余量
        sys.wait(10000)
    end

    -- 本轮发生过通话：实测 VoLTE/IMS 注销很慢（60 秒以上仍会拒绝 PSM+），
    -- 这里不再空等，直接静默重启（不播开机语音），重启后模块状态干净，下一轮正常休眠
    if _G.lp_had_call then
        log.warn("PSM", "本轮通话过，PSM+ 无法进入，静默重启后重新走一轮")
        if fskv then
            fskv.init()
            fskv.set("quiet_boot", 1)
        end
        sys.wait(3000)   -- 让 MQTT/日志收尾
        rtos.reboot()
        return
    end

    -- 休眠时长现取：AT+SLEEPTIMESET 改完对本轮休眠立即生效
    local sleep_sec = system_cfg.getSleepTime()
    log.info("PSM", "准备进入 PSM+，休眠", sleep_sec, "秒")

    _G.lp_sleeping = true

    -- 1、关 GPS（断电，GNSS 是最耗电外设）
    if exgnss and exgnss.close_all then
        exgnss.close_all()
    end

    -- 2、关指示灯（GPIO20 低电平点亮）
    gpio.setup(20, 1, gpio.PULLUP)

    -- 2.1、关功放和 Codec 电源，避免休眠期间漏电（PA=GPIO2，DAC=GPIO27，高电平供电）
    gpio.setup(2, 0)
    gpio.setup(27, 0)

    -- 3、关硬狗：休眠期间 CPU 停止，无法喂狗
    if wdt and wdt.close then
        _G.lp_dog_off = wdt.close()
        log.info("PSM", "关闭硬狗", _G.lp_dog_off)
    end

    -- 4、唤醒源一：底层定时器（休眠中依然计时，只触发一次）
    pm.dtimerStart(2, sleep_sec * 1000)

    -- 5、唤醒源二：GPIO22/WAKEUP5 按键（按键一端接 GPIO22，另一端串4.7K电阻接3.3V，按下为高电平，上升沿唤醒）
    -- 注意：PSM+ 唤醒必须用 WAKEUP 专用引脚ID（gpio.WAKEUP5），不能用普通GPIO号22，
    --       否则休眠后 AON 域不识别该中断，无法唤醒（官方 lowpower demo drv_psm.lua 同样用法）
    gpio.debounce(gpio.WAKEUP5, 500)
    gpio.setup(gpio.WAKEUP5, function() end, gpio.PULLDOWN, gpio.RISING)

    -- 6、进飞行模式，避免网络波动导致意外唤醒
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
        psm_mark("power" .. tostring(ok))
        sys.wait(10000)
        -- 能跑到这里说明脚本又继续运行了：要么 pm.power 被拒绝，要么睡着后又被唤醒
        psm_mark("resume" .. i)
        log.warn("PSM", "10 秒后脚本仍在运行，PSM+ 未生效")
    end
    psm_mark("reboot")
    log.warn("PSM", "进入 PSM+ 失败，重启复位模块状态")
    rtos.reboot()
end

-- 常规低功耗：联网后先报心跳；定位成功后再报 GPS（最多等 GPS_WAIT_SEC 秒）
local function normal_cycle()
    -- 1、等联网（先查状态再等事件，避免错过 IP_READY 后误判为无网）
    local ip_ok = wait_net(IP_WAIT_MS)
    log.info("PSM", "4G", ip_ok and "联网成功" or "联网超时（无网络/SIM卡异常）")

    -- 2、等 MQTT 连上（同样先查 mqtt_is_ready，再等 mqtt_conack）
    local mqtt_ok = false
    if ip_ok then
        mqtt_ok = wait_mqtt(MQTT_WAIT_MS)
    end
    log.info("PSM", "MQTT", mqtt_ok and "已连接" or "未连接")

    if not mqtt_ok then
        log.info("PSM", "无网络，跳过上报，直接休眠")
        return
    end

    -- 3、有网先上报一次心跳，紧跟一条运行状态（休眠时间 + 当前模式），不等 GPS
    protocols.pushBeatData()
    protocols.pushModeData()
    log.info("PSM", "心跳已上报", "休眠", system_cfg.getSleepTime(), "秒", "模式", _G.lp_find_mode)

    -- 4、再等 GPS 定位，定位成功立即上报一次 GPS（最多等 GPS_WAIT_SEC 秒）
    local waited = 0
    while waited < GPS_WAIT_SEC and not (exgnss and exgnss.is_fix()) do
        if _G.lp_find_mode == 1 then break end   -- 中途开启寻找模式就不等了
        sys.wait(1000)
        waited = waited + 1
    end
    local gps_ok = pushGpsOnce()
    log.info("PSM", "等待定位", waited, "秒", "GPS上报", gps_ok)

    sys.wait(2000)   -- 等 MQTT 把数据发出去
end

-- 寻找模式：不休眠常醒。GPS 按 GPSTIMESET 间隔（默认60秒）上报；
-- 心跳（及紧跟的31模式帧）固定每 60 秒一次，不受 GPSTIMESET 影响。收到关闭指令后返回
local FIND_HEART_MS = 60000  -- 寻找模式心跳间隔，固定60秒
local function find_mode_loop()
    log.info("FIND", "进入寻找模式：常醒，GPS每", system_cfg.getFindGpsTime(), "秒上报，心跳固定60秒")

    local heart_elapsed = FIND_HEART_MS  -- 进入寻找模式的第一轮就发一次心跳
    while _G.lp_find_mode == 1 do
        -- 每轮重新判断连接状态：中途断网/重连都能自动恢复上报
        local ip_ok = wait_net(MQTT_WAIT_MS)
        local mqtt_ok = false
        if ip_ok then
            mqtt_ok = wait_mqtt(MQTT_WAIT_MS)
        end

        if mqtt_ok then
            -- GPS 每轮都报（未定位时 pushGpsOnce 内部跳过）
            local gps_ok = pushGpsOnce()
            -- 心跳+31模式帧：固定60秒一次
            local beat = false
            if heart_elapsed >= FIND_HEART_MS then
                protocols.pushBeatData()
                protocols.pushModeData()
                heart_elapsed = 0
                beat = true
            end
            log.info("FIND", "本轮上报完成", "GPS", gps_ok, "心跳", beat, "休眠", system_cfg.getSleepTime(), "秒", "模式", _G.lp_find_mode)
        else
            log.warn("FIND", "4G/MQTT 未就绪，本轮跳过上报", "4G", ip_ok, "MQTT", mqtt_ok)
        end
        -- 到下一个GPS上报点（每轮现取 GPSTIMESET 间隔，改完下一轮生效），或收到 AT+FINDSET=0（find_mode_off）立即醒来
        local gps_ms = system_cfg.getFindGpsTime() * 1000
        sys.waitUntil("find_mode_off", gps_ms)
        heart_elapsed = heart_elapsed + gps_ms
    end
    log.info("FIND", "寻找模式已关闭，切回常规低功耗模式")
end

sys.taskInit(function()
    -- 上次进入 PSM+ 的进度：powerfalse=pm.power 被拒绝；powertrue=已发起进入但脚本又活过来；reboot=失败重启
    if fskv then
        fskv.init()
        log.info("PSM", "上次进入 PSM+ 的进度", fskv.get("psm_mark"))
    end
    local r1, r2, r3, r4 = pm.lastReson()
    log.info("PSM", "本次开机原因", r1, r2, r3, r4, "定时器唤醒ID", pm.dtimerWkId())
    log.info("PSM", "本轮休眠", SLEEP_SEC, "秒，等到位最长", GPS_WAIT_SEC, "秒", "寻找模式", _G.lp_find_mode)

    -- PSM+ 唤醒会保留飞行模式（lastState 3=深睡眠 4=休眠开机），必须主动退出，
    -- 否则唤醒后不搜网、识别不到 SIM 卡
    if r2 == 3 or r2 == 4 then
        log.info("PSM", "休眠唤醒，退出飞行模式")
        mobile.flymode(0, false)
    end

    while true do
        if _G.lp_find_mode == 1 then
            find_mode_loop()
        else
            normal_cycle()
        end
        enter_psm_plus()
    end
end)
