local mpu6xxx = require "mpu6xxx"
-- local bmx = require "bmx"

i2cid = 1
i2c_speed = i2c.FAST

-- ============================== 惯导(03类型)上报总开关 ==============================
--   true  = 按 pushTime.instime 默认 30 秒，定时上报 03 类型惯导数据（原默认行为）
--   false = 关掉 03 类型上报，但 init/读数据/日志打印/运动判断/心跳运动位 全部保留
--          （用户当前要求：先关掉不上报，但代码不要删，不影响 6050 其它功能）
--   想恢复上报，只改下面这一行即可，其他地方都不用动
local INSTIME_REPORT_ENABLE = false

-- ===================== 运动/静止判断（MPU6050） 每秒1次日志 =====================
-- 用户指定规则（陀螺仪 + 加速度浮动双判据 + 静止延时10秒防抖）：
--   判静止 = 连续 10 秒，每秒**同时**满足：
--      ① 陀螺仪：|gx| < 1.000 且 |gy| < 1.000 且 |gz| < 1.000      （单位 deg/10s）
--      ② 加速度：本秒 ax/ay/az 与「防抖起始秒的基准值」之差的绝对值 ≤ 20.000 mg
--          （覆盖"缓慢平移/倾斜"：陀螺仪没有旋转，但 ax/ay/az 重力分量会变）
--   判运动 = 任一秒 ① 或 ② 任一不满足 → 立即切运动，静止计数器清零（响应快）
-- ------------------------------------------------------------------------------
local GYRO_STILL_MAX       = 1.000   -- deg/10s，陀螺仪静止阈值
local ACC_STILL_MAX_DELTA  = 20.000  -- mg，加速度各轴相对防抖基准值的最大允许浮动（20mg=±0.02g）
local STILL_NEED_SEC       = 10      -- 需要连续满足 STILL_NEED_SEC 秒，才真正判为静止

local motion_state = "初始化"    -- 当前对外状态：运动 / 静止 / 初始化
local still_cnt    = 0           -- 连续满足静止条件的秒数计数器
local base_ax, base_ay, base_az  -- 防抖期加速度基准值（still_cnt 从 0→1 那一秒的 ax/ay/az）
local read_error_cnt = 0         -- 连续读数失败计数

-- 统一的「设置运动状态」辅助函数：改 local motion_state 的同时，同步写心跳用的全局共享表
--   静止 → helmet_status.motion = 0
--   其它（初始化 / 传感器未就绪 / 运动）→ helmet_status.motion = 1（保守记为运动）
local function set_motion_state(v)
    motion_state = v
    _G.helmet_status = _G.helmet_status or { motion = 1, wear = 1 }
    _G.helmet_status.motion = (motion_state == "静止") and 0 or 1
end
set_motion_state("初始化")  -- 初始状态也同步写全局

local last_accel = {x=0, y=0, z=0}
local last_gyro  = {x=0, y=0, z=0}
local last_acc_norm = 0
local last_gyro_maxabs = 0

-- 独立每秒读一次 6050（不和原 30s 上报流程耦合，不做 init，只做读取）
-- 注意：LuatOS 基于 Lua5.1，不支持 goto / continue 语法，全部用 if/else 包住
sys.taskInit(function()
    sys.wait(4000)  -- 等开机流程、MPU6050 第一次初始化就绪
    while true do
        -- 1. 读一次数据（如果和 30s 周期的 init 抢 I2C 失败了，就跳过当次，等下一秒）
        local accel, gyro
        local ok, err = pcall(function()
            accel = mpu6xxx.get_accel()
            gyro  = mpu6xxx.get_gyro()
        end)
        if (not ok) or (not accel) or (not gyro) or (not accel.x) then
            read_error_cnt = read_error_cnt + 1
            if read_error_cnt >= 5 then
                log.info("MPU6050", "读数连续失败，状态无法判断", read_error_cnt)
                set_motion_state("传感器未就绪")
            end
            log.info("运动状态", string.format("%-8s | 加速度模长:%6smg | 陀螺仪:%4sdeg/10s | ax:%6s ay:%6s az:%6s | gx:%5s gy:%5s gz:%5s",
                motion_state, "-", "-", "-","-","-", "-","-","-"))
        else
            read_error_cnt = 0
            last_accel = accel
            last_gyro  = gyro

            -- 2. 计算：合成加速度模长(mg) + 陀螺仪3轴最大绝对值(deg/10s)
            local ax, ay, az = (accel.x or 0), (accel.y or 0), (accel.z or 0)
            local gx, gy, gz = (gyro.x  or 0), (gyro.y  or 0), (gyro.z  or 0)
            local acc_norm  = math.floor(math.sqrt(ax*ax + ay*ay + az*az) + 0.5)
            local gmax = math.max(math.abs(gx), math.abs(gy), math.abs(gz))
            last_acc_norm = acc_norm
            last_gyro_maxabs = gmax

            -- 3. 静止条件判断（陀螺仪 + 加速度浮动双判据 + 静止延时10秒防抖）
            --    规则：
            --      still_cnt == 0 （未开始累计）：若陀螺仪合格 → 存当前 ax/ay/az 为基准，still_cnt = 1（基准秒）
            --      still_cnt >= 1 （累计中/已稳定）：陀螺仪合格 且 |Δax|,|Δay|,|Δaz| 都 ≤ 20mg → still_cnt + 1
            --      任一秒任一条件失败 → still_cnt = 0，基准值清空，立即判运动（响应快）
            --      连续 still_cnt >= STILL_NEED_SEC → 最终判"静止"
            local agx, agy, agz = math.abs(gx), math.abs(gy), math.abs(gz)
            local gyro_ok = (agx < GYRO_STILL_MAX) and (agy < GYRO_STILL_MAX) and (agz < GYRO_STILL_MAX)

            -- 与当前基准值的差值（只在 still_cnt>=1 时有意义；为日志显示统一计算）
            local d_ax = base_ax ~= nil and (ax - base_ax) or 0
            local d_ay = base_ay ~= nil and (ay - base_ay) or 0
            local d_az = base_az ~= nil and (az - base_az) or 0
            local ad_ax, ad_ay, ad_az = math.abs(d_ax), math.abs(d_ay), math.abs(d_az)
            local acc_delta_ok = (ad_ax <= ACC_STILL_MAX_DELTA) and
                                 (ad_ay <= ACC_STILL_MAX_DELTA) and
                                 (ad_az <= ACC_STILL_MAX_DELTA)

            local now_qualified = false
            if still_cnt == 0 then
                if gyro_ok then
                    -- 防抖第 1 秒：陀螺仪合格，用当前值建立新基准，直接记 1 秒
                    base_ax, base_ay, base_az = ax, ay, az
                    still_cnt = 1
                    now_qualified = true
                end
            else
                -- 累计中：陀螺仪 + 加速度浮动都要合格
                now_qualified = gyro_ok and acc_delta_ok
                if now_qualified then
                    still_cnt = still_cnt + 1
                end
            end

            if now_qualified then
                if still_cnt >= STILL_NEED_SEC then
                    if motion_state ~= "静止" then
                        log.info("运动状态", string.format(
                            ">>> 状态变更: %s → 静止 (连续%d秒 陀螺|gx|=%.3f |gy|=%.3f |gz|=%.3f<%.1f  Δa:%.2f/%.2f/%.2fmg ≤ %.2f)",
                            motion_state, still_cnt,
                            agx, agy, agz, GYRO_STILL_MAX,
                            d_ax, d_ay, d_az, ACC_STILL_MAX_DELTA))
                    end
                    set_motion_state("静止")
                end
                -- still_cnt < STILL_NEED_SEC：保持原状态（运动/初始化），继续累计
            else
                -- 不满足 → 计数器和基准全部清零，立即判运动
                if still_cnt > 0 then
                    still_cnt = 0
                    base_ax, base_ay, base_az = nil, nil, nil
                end
                if motion_state ~= "运动" then
                    local reasons = {}
                    if not gyro_ok then
                        if agx >= GYRO_STILL_MAX then table.insert(reasons, string.format("|gx|=%.3f≥%.1f", agx, GYRO_STILL_MAX)) end
                        if agy >= GYRO_STILL_MAX then table.insert(reasons, string.format("|gy|=%.3f≥%.1f", agy, GYRO_STILL_MAX)) end
                        if agz >= GYRO_STILL_MAX then table.insert(reasons, string.format("|gz|=%.3f≥%.1f", agz, GYRO_STILL_MAX)) end
                    end
                    if (not acc_delta_ok) and (base_ax ~= nil) then
                        if ad_ax > ACC_STILL_MAX_DELTA then table.insert(reasons, string.format("Δax=%.3fmg>%.2f", d_ax, ACC_STILL_MAX_DELTA)) end
                        if ad_ay > ACC_STILL_MAX_DELTA then table.insert(reasons, string.format("Δay=%.3fmg>%.2f", d_ay, ACC_STILL_MAX_DELTA)) end
                        if ad_az > ACC_STILL_MAX_DELTA then table.insert(reasons, string.format("Δaz=%.3fmg>%.2f", d_az, ACC_STILL_MAX_DELTA)) end
                    end
                    log.info("运动状态", ">>> 状态变更: ", motion_state, " → 运动 原因:", #reasons > 0 and table.concat(reasons, " | ") or "(起始秒未建立基准)")
                end
                set_motion_state("运动")
            end

            -- 4. 每秒一行日志：状态 + 累计稳定进度 + 加速度模长 + 陀螺仪三轴绝对值 + Δax/Δay/Δaz(相对基准偏差)
            local s_dax, s_day, s_daz
            if still_cnt >= 1 and base_ax ~= nil then
                s_dax = string.format("%+8.3f", d_ax)
                s_day = string.format("%+8.3f", d_ay)
                s_daz = string.format("%+8.3f", d_az)
            else
                s_dax, s_day, s_daz = "--------", "--------", "--------"
            end
            log.info("运动状态", string.format(
                "%-8s 已稳定%2d/%ds | 加速度模长:%7.2fmg | |gx|:%6.3f |gy|:%6.3f |gz|:%6.3f | Δax:%s Δay:%s Δaz:%s mg",
                motion_state,
                still_cnt, STILL_NEED_SEC,
                acc_norm + 0.0,
                agx, agy, agz,
                s_dax, s_day, s_daz
            ))
        end
        sys.wait(1000)
    end
end)

-- 停止录音
sys.subscribe("AUDIO_RECORD_DONE", function()
    sys.taskInit(function()
        log.info("stop_record", "停止录音,重新初始化陀螺仪")
        i2c.setup(i2cid,i2c_speed)
        mpu6xxx.init(i2cid)--初始化,传入i2c_id
    end)
end)

----------------------------------------------------------------------
-- TTS 语音播报 / 下发录音播放 完成后，延迟 3 秒再重初始化 MPU6050
--   触发事件：exaudio.lua L124 每次 PLAY_DONE 固定 sys.publish("playDone")
--   为什么要等 3 秒：ES8311 音频 Codec 和 MPU6050 共用 I2C1，
--     语音播放期间 codec init / i2c 复位会把总线占住（你日志里 I2C_MasterSetup + D/audio codec init es8311），
--     期间 imu 每秒读 task 会读到 ax/ay/az/gx/gy/gz 全 0 → still_cnt==0 时存全 0 基准 →
--     I2C 恢复正常值后 Δ 差值瞬间几百 mg → 误判运动。
--   按用户需求：播放完毕后 sys.wait(3000) 等总线完全稳定，再 i2c.setup + mpu6xxx.init，
--     顺手清空静止计数器和基准值，避免残留的全 0 基准误触发运动判定。
--   【原录音完 AUDIO_RECORD_DONE 的"立即 init"逻辑一字未动，保持原行为】
----------------------------------------------------------------------
sys.subscribe("playDone", function()
    sys.taskInit(function()
        log.info("imu", "[PLAY_DONE] 语音播放完毕，等待 3 秒让 I2C 总线稳定后重初始化 MPU6050")
        sys.wait(3000)
        i2c.setup(i2cid, i2c_speed)
        mpu6xxx.init(i2cid)
        -- 重初始化后清空「静止防抖计数器 + 加速度基准值」
        still_cnt = 0
        base_ax, base_ay, base_az = nil, nil, nil
        log.info("imu", "[PLAY_DONE] MPU6050 重初始化完成，静止计数器与基准值已清空")
    end)
end)

sys.subscribe("instimepush", function()

end)

sys.taskInit(function()

    -- bmx.init(i2cid)--初始化,传入i2c_id

    ----------------------------------------------------------------------
    -- 【首次初始化提前到开机 10 秒】
    --   原代码 while 循环第一行 sys.wait(instime=30s) 才执行 mpu6xxx.init，
    --   导致开机前 30 秒 MPU6050 一直处于上电 sleep 模式，1 秒状态 task 读数一直失败。
    --   现在先执行 1 次「10 秒 init + 读数据上报」，之后再按 instime 默认 30 秒周期上报。
    --   效果：10 秒后 6050 就初始化好，状态日志不再一直"传感器未就绪"；
    --         原 03 类型惯性导航上报频率保持不变（默认还是 30s/次）。
    ----------------------------------------------------------------------
    do
        sys.wait(10 * 1000)
        sys.publish("power_en", 2, 1)
        sys.wait(1000)
        i2c.setup(i2cid, i2c_speed)
        mpu6xxx.init(i2cid)
        sys.wait(1000)

        -- 首次也做一次「读数据 + 上报」，避免默认 30s 空窗
        local temp = mpu6xxx.get_temp()
        if temp then log.info("6050temp", temp) end
        local accel = mpu6xxx.get_accel()
        if accel and accel.x ~= nil then
            log.info("6050accel", "accel.x", accel.x, "accel.y", accel.y, "accel.z", accel.z)
            local gyro = mpu6xxx.get_gyro()
            if gyro then
                log.info("6050gyro", "gyro.x", gyro.x, "gyro.y", gyro.y, "gyro.z", gyro.z)
                if INSTIME_REPORT_ENABLE then
                    protocols.pushGyroscope(
                        accel.x..","..accel.y..","..accel.z,
                        gyro.x..","..gyro.y..","..gyro.z,
                        ""
                    )
                else
                    log.info("imu", "惯导(03类型)上报已关闭(INSTIME_REPORT_ENABLE=false)，跳过本次MQTT发送")
                end
            end
        end
    end

    while 1 do
        sys.wait(system_cfg.pushTime.instime*1000)   -- 之后按默认 30s 周期上报（03类型节奏不变）
        sys.publish("power_en",2,1)
        sys.wait(1000)
        i2c.setup(i2cid,i2c_speed)
        -- sys.wait(500)
        mpu6xxx.init(i2cid)
        sys.wait(1000)

        -- 气压计数据
        -- local bmx_data = bmx.get_data()
        -- if bmx_data.temp then
        --     log.info("bmx_data_data.temp:"..(bmx_data.temp).."°C")
        -- end
        -- if bmx_data.press then
        --     log.info("bmx_data_data.press:"..(bmx_data.press).."hPa")
        -- end
        -- if bmx_data.high then
        --     log.info("bmx_data_data.high:"..(bmx_data.high).."m")
        -- end
        -- if bmx_data.hum then
        --     log.info("bmx_data_data.hum:"..(bmx_data.hum).."%")
        -- end
        -- 六轴传感器数据
        local temp = mpu6xxx.get_temp()--获取温度
        log.info("6050temp", temp)
        local accel = mpu6xxx.get_accel()--获取加速度

        log.info("6050accel", "accel.x",accel.x,"accel.y",accel.y,"accel.z",accel.z)
        local gyro = mpu6xxx.get_gyro()--获取陀螺仪

        log.info("6050gyro", "gyro.x",gyro.x,"gyro.y",gyro.y,"gyro.z",gyro.z)
        -- 数据上传
        if INSTIME_REPORT_ENABLE then
            protocols.pushGyroscope(accel.x..","..accel.y..","..accel.z,gyro.x..","..gyro.y..","..gyro.z,"")
        else
            log.info("imu", "惯导(03类型)上报已关闭(INSTIME_REPORT_ENABLE=false)，跳过本次MQTT发送")
        end
    end
end)