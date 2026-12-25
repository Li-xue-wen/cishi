--[[
PSM+ 超低功耗休眠（pm.power(pm.WORK_MODE, 3)）

逻辑：
    1、GPIO22 接全方位震动传感器，正常运行时配置为双边沿中断；
       只要 GPIO22 有电平跳变（震动）就把静止计时清零。
    2、连续 120 秒没有跳变（一直保持同一个电平）视为静止，自动进入 PSM+ 休眠。
    3、进入休眠前把 GPIO22（= gpio.WAKEUP5）配置为下降沿唤醒；
       震动使传感器输出电平跳变时唤醒模块，唤醒等同重启，脚本从头执行，
       重新联网、定位、上报，然后再次按静止时长判断是否休眠。

注意：
    - PSM+ 必须用 WAKEUP 专用引脚 ID（gpio.WAKEUP5），不能用普通 GPIO 号 22；
      官方资料明确 gpio.WAKEUP5 与 GPIO22 是同一个物理引脚。
    - 唤醒边沿默认按常见震动传感器（静止高、震动输出低脉冲）配置为 FALLING；
      若你的传感器相反，把 gpio.FALLING 改成 gpio.RISING。
    - 休眠期间 CPU 停止，必须关闭硬狗，否则会被看门狗复位。
    - 插着 USB 调试时通常无法进入 PSM+，属正常现象。
]]

local VIB_GPIO   = 22     -- 震动传感器输入引脚
local STATIC_SEC = 120    -- 连续静止多少秒进入休眠
local SAMPLE_MS  = 1000   -- 静止检测周期（毫秒）

local idle_sec = 0        -- 连续静止秒数
local sleeping = false    -- 是否正在执行休眠流程
local alarm_on = false    -- 爆闪/蜂鸣是否开启，开启期间禁止休眠

log.info("PSM", "低功耗监测启动", "GPIO" .. VIB_GPIO, "静止阈值" .. STATIC_SEC .. "s")

-- 1、正常运行时：GPIO22 输入 + 双边沿中断，任何跳变都说明有震动
-- 震动传感器输出抖动很大，加 200ms 消抖，避免毫秒级连续跳变刷屏
gpio.debounce(VIB_GPIO, 200)
local last_edge_log_sec = 0
gpio.setup(VIB_GPIO, function(val)
    idle_sec = 0
    -- 跳变日志每秒最多打印一条，避免高频震动刷屏
    local now = os.time()
    if now ~= last_edge_log_sec then
        last_edge_log_sec = now
        log.info("PSM", "震动/电平跳变", "GPIO22电平", val, "静止计时清零")
    end
end, gpio.PULLUP, gpio.BOTH)

-- 爆闪/蜂鸣状态：由 mqttfun 收到 AT+STROBE 指令后发布
-- 开启期间禁止休眠；关闭后静止计时从 0 重新开始
sys.subscribe("strobe_set", function(strobe, buzzer)
    alarm_on = strobe or buzzer or false
    idle_sec = 0
    if alarm_on then
        log.info("PSM", "爆闪/蜂鸣开启，暂停休眠计时")
    else
        log.info("PSM", "爆闪/蜂鸣关闭，重新开始静止计时")
    end
end)

-- 2、每秒累计静止时长，达到阈值后发布休眠事件
sys.timerLoopStart(function()
    if sleeping then return end
    -- 爆闪或蜂鸣开启期间不允许休眠，计时保持清零
    if alarm_on then
        idle_sec = 0
        return
    end
    idle_sec = idle_sec + 1
    -- 每秒打印一次静止时间，方便调试
    log.info("PSM", "静止时间", idle_sec .. "/" .. STATIC_SEC .. "s",
             "GPIO22电平", gpio.get(VIB_GPIO))
    if idle_sec >= STATIC_SEC then
        idle_sec = 0
        sys.publish("lp_auto_sleep")
    end
end, SAMPLE_MS)

-- 3、进入 PSM+；正常情况不会返回，唤醒后脚本从头执行
local function enter_psm_plus()
    if sleeping then return end
    -- 爆闪/蜂鸣开启中不允许休眠（与定时器判断双保险）
    if alarm_on then
        idle_sec = 0
        log.info("PSM", "爆闪/蜂鸣开启中，暂不休眠")
        return
    end
    sleeping = true
    -- 通知 flashled 停止驱动所有灯/蜂鸣器，避免断电瞬间灯停在点亮状态
    _G.PSM_SLEEP = true
    log.info("PSM", "连续静止", STATIC_SEC, "秒，进入 PSM+ 休眠")

    -- 关闭耗电外设
    if exgnss and exgnss.close_all then exgnss.close_all() end
    pwm.setDuty(1, 0)                  -- 蜂鸣器静音
    gpio.setup(20, 1, gpio.PULLUP)     -- GPS 灯灭
    gpio.setup(27, 1, gpio.PULLUP)     -- 4G 灯灭

    -- 休眠期间 CPU 停止，关闭硬狗
    if wdt and wdt.close then
        log.info("PSM", "关闭硬狗", wdt.close())
    end

    -- GPIO22 = WAKEUP5：震动产生低电平脉冲 -> 下降沿唤醒
    gpio.debounce(gpio.WAKEUP5, 20)
    gpio.setup(gpio.WAKEUP5, function() end, gpio.PULLUP, gpio.FALLING)

    -- PWM 持续输出会被判定为“pwm正在工作”，休眠前关闭（唤醒重启后会重新初始化）
    pwm.close(1)

    -- 进休眠前再确认外设关闭；flashled 收到 PSM_SLEEP 后已停止驱动灯和蜂鸣器
    gpio.setup(20, 1, gpio.PULLUP)
    gpio.setup(27, 1, gpio.PULLUP)

    local can_sleep, level = pm.check()
    log.info("PSM", "能否休眠", can_sleep, "最低休眠级别", level,
             "（插 USB 时无法进入 PSM+，请拔掉 USB 用电池供电测试）")

    -- 进飞行模式，避免网络波动导致意外唤醒
    mobile.flymode(0, true)
    sys.wait(500)

    pm.power(pm.WORK_MODE, 3)

    -- 80 秒后还能执行到这里，说明没有进入 PSM+，最常见原因是插着 USB
    sys.wait(80000)
    log.warn("PSM", "未进入 PSM+，请拔掉 USB 用电池供电测试；恢复运行后 30 秒再试")

    -- 恢复运行状态，避免停在飞行模式 / GPS 关闭 / 灯灭
    _G.PSM_SLEEP = false
    mobile.flymode(0, false)
    sys.publish("sys_startGPS", 1)
    pwm.setup(1, 2700, 0)
    pwm.start(1)
    if wdt and wdt.init then wdt.init(9000) end  -- 恢复硬狗（喂狗定时器一直在跑）
    sleeping = false
    idle_sec = STATIC_SEC - 30
end

-- 4、休眠触发任务
sys.taskInit(function()
    while true do
        sys.waitUntil("lp_auto_sleep")
        enter_psm_plus()
        sleeping = false
        sys.wait(1000)
    end
end)

-- 5、休眠唤醒后（等同重启）需要退出飞行模式，否则不搜网
sys.taskInit(function()
    local r1, r2 = pm.lastReson()
    log.info("PSM", "本次开机原因", r1, r2)
    if r2 == 3 or r2 == 4 then
        log.info("PSM", "休眠唤醒，退出飞行模式")
        mobile.flymode(0, false)
    end
end)
