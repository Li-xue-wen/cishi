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

-- ============== MPU6050 跌倒检测（量产版，安全帽戴在人头上场景，100Hz 独立采样 3 阶段状态机）==============
-- 原理（工地安全帽佩戴场景，用户明确要求：帽子戴在头上，摔倒后姿势不固定、人会挣扎，所以去掉角度/静止3秒）：
--   ① 失重阶段：连续 150ms 合成加速度 ≤ 520mg（人真的摔倒了/从台阶滑了，头部自由下落）
--   ② 撞击阶段：失重结束后 600ms 内，任一帧合成加速度 ≥ 1950mg（头/肩/背撞击地面瞬间）
--   ③ 落地稳定防抖：撞击后 **前 500ms 物理回弹缓冲** + **后 1000ms 稳定期**
--        稳定期 100 帧（1000ms）内，有 ≥ 75 帧的合成加速度在 [800, 1200] mg 范围内
--        → 物理含义：撞击完之后真的"落地稳定在 1g 重力加速度左右"了
--        → 防误报场景：工人随手把帽子扔出去撞墙（失重+撞击都满足，但之后继续翻滚/多段撞，稳定帧不够）
--   ④ 30s 冷却期：确认跌倒后 30 秒内不再重复上报/播报，避免刷屏
--
-- 触发后动作（用户指定）：
--   (a) 上报 TYPE=09 消息（格式 @Helmet,IMEI,09,01,CRC*）
--   (b) 本地 TTS 播报「检测到跌倒」（走 app.audio_play 串行队列，不会抢占）
-- ------------------------------------------------------------------------------
local FALL_FRAME_MS            = 10     -- 每 10ms 读一次（100Hz，工业界标准跌倒采样率）
local FALL_WEIGHTLESS_MAX_MG   = 520    -- 阶段① 失重阈值：≤ 这个值就算失重帧
local FALL_WEIGHTLESS_FRAMES   = 15     -- 阶段① 连续命中 15 帧 = 150ms
local FALL_IMPACT_WIN_FRAMES   = 60     -- 阶段② 失重结束后 60 帧 = 600ms 内必须出撞击
local FALL_IMPACT_MIN_MG       = 1950   -- 阶段② 撞击阈值：≥ 这个值就算撞击帧（±2g 量程 95% 满量程）
-- 阶段③ 落地稳定防抖
local FALL_STABLE_TOTAL_MS     = 1500   -- 阶段③ 总 1500ms = 150 帧
local FALL_STABLE_DEBOUNCE_MS  = 500    -- 阶段③ 前 500ms = 物理回弹缓冲期（不统计，吃撞击后的回弹/余震）
local FALL_STABLE_MIN_MG       = 800    -- 阶段③ 稳定期：|a| 下限 800mg（≈0.8g，人体轻微晃动的下限）
local FALL_STABLE_MAX_MG       = 1200   -- 阶段③ 稳定期：|a| 上限 1200mg（≈1.2g，挣扎/轻微起身的上限）
local FALL_STABLE_NEED_FRAMES  = 75     -- 阶段③ 稳定期 100 帧中，至少 75 帧落在 [800,1200]mg（75% 占比，允许挣扎/小幅移动）
-- 阶段④ 冷却
local FALL_COOLDOWN_MS         = 10000  -- 阶段④ 冷却 10 秒 = 1000 帧（用户指定，原 30 秒）
local FALL_INIT_IGNORE_FRAMES  = 100    -- mpu6xxx.init 后忽略 100 帧 = 1 秒（I2C 复位期间乱码）
local FALL_I2C_FAIL_LOG_PERIOD = 500    -- 每 500 帧（5s）汇总统计一次 I2C 读失败

-- 跌倒状态机状态（字符串避免魔数，日志也直接能用）
local FALL_ST_IDLE       = "IDLE"       -- 空闲：等失重命中
local FALL_ST_WEIGHTLESS = "WEIGHTLESS" -- 失重命中：连续计帧数，等撞击
local FALL_ST_STABILIZE  = "STABILIZE"  -- 防抖稳定中（撞击已命中）：前500ms缓冲 + 后1000ms计数稳定帧
local FALL_ST_CONFIRMED  = "CONFIRMED"  -- 已确认：已上报+播报，进入冷却计数
local FALL_ST_COOLDOWN   = "COOLDOWN"   -- 冷却期：不计任何数据，期满回 IDLE

local fall_state            = FALL_ST_IDLE
local fall_stage_frame_cnt  = 0          -- 当前状态累计帧数（各阶段复用）
local fall_weightless_min   = 10000      -- 阶段①失重期间记录的最小 |a|（日志展示）
local fall_impact_max       = 0          -- 阶段②撞击期间记录的最大 |a|（日志展示）
-- 阶段③稳定期新增变量
local fall_stable_in_range_cnt = 0       -- 阶段③稳定期内，|a|落在[800,1200]的累计帧数
local fall_stable_outlier_cnt    = 0     -- 阶段③稳定期内，|a|落在范围外的累计帧数（日志展示）
local fall_init_ignore      = FALL_INIT_IGNORE_FRAMES*2  -- 开机先冷却 2 秒（开机 I2C 杂波）
local fall_total_frames     = 0          -- 累计采样帧（5s 汇总日志用）
local fall_fail_frames      = 0          -- 累计读失败帧（5s 汇总日志用）
local fall_last_fail_log_frame = 0

-- 工具：跌倒真的确认后，统一在这里上报 + 播报（串行安全，包 pcall）
local function fall_confirm_and_report()
    log.warn("fall_det", string.format(
        "★★★ 跌倒检测确认(3阶段全命中：失重+撞击+落地稳定) |失重最小|a|=%dmg 撞击最大|a|=%dmg 稳定期达标帧≥%d/100 ★★★",
        fall_weightless_min, fall_impact_max, FALL_STABLE_NEED_FRAMES))

    -- (1) 语音播报：走 app.audio_play 串行 FIFO（和 keybord.lua/flashled.lua/mqttfun.lua 一致）
    --     主路径：_G.app.audio_play（main.lua L20  app = require "app"  挂到全局 app）
    --     兜底  ：require("app").audio_play（如果未来 main.lua 改加载顺序）
    local played = false
    if _G.app and _G.app.audio_play then
        local ok_a, err_a = pcall(_G.app.audio_play, "检测到跌倒")
        if ok_a then
            played = true
        else
            log.warn("fall_det", "主路径 app.audio_play(\"检测到跌倒\") 异常:", err_a)
        end
    end
    if not played then
        local app_ok, app_mod = pcall(require, "app")
        if app_ok and app_mod and app_mod.audio_play then
            local ok_b, err_b = pcall(app_mod.audio_play, "检测到跌倒")
            if not ok_b then log.warn("fall_det", "兜底 app.audio_play 异常:", err_b) end
        else
            log.warn("fall_det", "找不到 app.audio_play，跳过语音播报")
        end
    end

    -- (2) 上报 09 类型（main.lua L22  protocols=require "protocols"  挂到 _G.protocols）
    --     主路径：_G.protocols.pushFallDetected；兜底：再 require 一次
    local pushed = false
    if _G.protocols and _G.protocols.pushFallDetected then
        local ok_p, err_p = pcall(_G.protocols.pushFallDetected)
        if ok_p then
            pushed = true
        else
            log.error("fall_det", "主路径 protocols.pushFallDetected(09类型) 上报异常:", err_p)
        end
    end
    if not pushed then
        local pok, pmod = pcall(require, "protocols")
        if pok and pmod and pmod.pushFallDetected then
            local ok_q, err_q = pcall(pmod.pushFallDetected)
            if not ok_q then log.error("fall_det", "兜底 protocols.pushFallDetected 异常:", err_q) end
        else
            log.error("fall_det", "找不到 protocols.pushFallDetected，跳过上报09类型")
        end
    end

    log.info("fall_det", "上报 + 语音播报已提交，进入 "..tostring(FALL_COOLDOWN_MS/1000).." 秒冷却期")
end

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

-- ============== MPU6050 跌倒检测（100Hz 独立采样 Task，和上面的 1Hz 运动判断完全解耦）==============
--   不修改任何原 1Hz 运动判断、03 类型上报开关、PLAY_DONE 重初始化逻辑，纯新增独立线程。
--   【重要】全程只用 Lua 5.1 兼容语法：无 goto / 无 do-block 里 return 退出函数
--          "continue" 语义通过「把单帧逻辑抽到局部函数 + 在局部函数里 return」实现
sys.taskInit(function()
    -- 等开机 + 首次 10 秒 init 块完成再开始采样（避免前几秒全 0 误触发）
    sys.wait(12 * 1000)
    log.info("fall_det", "100Hz 跌倒检测采样task已启动（单帧="..FALL_FRAME_MS.."ms，安全帽戴头场景），"
        .."①失重"..FALL_WEIGHTLESS_FRAMES.."帧("..(FALL_WEIGHTLESS_FRAMES*FALL_FRAME_MS).."ms)<="..FALL_WEIGHTLESS_MAX_MG.."mg → "
        .."②"..FALL_IMPACT_WIN_FRAMES.."帧内撞击>="..FALL_IMPACT_MIN_MG.."mg → "
        .."③落地稳定"..(FALL_STABLE_TOTAL_MS/1000).."s(前"..(FALL_STABLE_DEBOUNCE_MS/1000).."s缓冲) 稳定期"..
        tostring((FALL_STABLE_TOTAL_MS-FALL_STABLE_DEBOUNCE_MS)/1000).."s内["..FALL_STABLE_MIN_MG..","..FALL_STABLE_MAX_MG.."]mg≥"..FALL_STABLE_NEED_FRAMES.."帧")

    -- 每帧处理：抽成局部函数，函数里 return = 跳过本帧后续逻辑（等价 continue，Lua 5.1 绝对安全）
    local function process_one_frame()
        -- (0) 初始化冷却窗口：mpu6xxx.init 后 1 秒内的帧直接忽略，避免 I2C 复位期间乱码
        fall_total_frames = fall_total_frames + 1
        if fall_init_ignore > 0 then
            fall_init_ignore = fall_init_ignore - 1
            return   -- continue：本帧不推进状态机
        end

        -- (1) 用 pcall 读一帧（ES8311/TTS 占用 I2C1 时读失败是正常的）
        local accel
        local r_ok = pcall(function()
            accel = mpu6xxx.get_accel()
        end)
        local ax, ay, az, abs_a
        if r_ok and accel and accel.x and accel.y and accel.z then
            ax = accel.x + 0
            ay = accel.y + 0
            az = accel.z + 0
            abs_a = math.sqrt(ax*ax + ay*ay + az*az)
        else
            fall_fail_frames = fall_fail_frames + 1
            r_ok = false
        end

        -- 每 500 帧（5s）打一条 I2C 失败汇总日志（避免长时间刷屏看不到健康度）
        if (fall_total_frames - fall_last_fail_log_frame) >= FALL_I2C_FAIL_LOG_PERIOD then
            local rate = 0
            if fall_total_frames > 0 then
                rate = math.floor(1000 * fall_fail_frames / fall_total_frames) / 10
            end
            log.info("fall_det", string.format("采样健康度 总帧:%d 失败:%d (%.1f%%) |当前状态:%s|",
                fall_total_frames, fall_fail_frames, rate, fall_state))
            fall_last_fail_log_frame = fall_total_frames
        end

        -- 读失败的帧不推状态机
        if not r_ok then
            return   -- continue
        end

        -- 冷却期：任何帧不推进状态机（放在读数据之后，保证健康度统计依然跑）
        if fall_state == FALL_ST_COOLDOWN then
            fall_stage_frame_cnt = fall_stage_frame_cnt + 1
            if fall_stage_frame_cnt >= math.floor(FALL_COOLDOWN_MS / FALL_FRAME_MS) then
                log.info("fall_det", string.format(
                    "状态: %s → %s （%ds 冷却结束，重新开始检测）",
                    FALL_ST_COOLDOWN, FALL_ST_IDLE, FALL_COOLDOWN_MS/1000))
                fall_state = FALL_ST_IDLE
                fall_stage_frame_cnt = 0
            end
            return
        end

        -- 已确认态：一次性动作，做完直接进冷却
        if fall_state == FALL_ST_CONFIRMED then
            fall_confirm_and_report()
            fall_state = FALL_ST_COOLDOWN
            fall_stage_frame_cnt = 0
            fall_weightless_min = 10000
            fall_impact_max = 0
            return
        end

        -- ============ 以下状态均需 abs_a 判断 ============
        if fall_state == FALL_ST_IDLE then
            -- 【阶段① IDLE：等失重命中】
            if abs_a <= FALL_WEIGHTLESS_MAX_MG then
                fall_stage_frame_cnt = fall_stage_frame_cnt + 1
                local abs_a_floor = math.floor(abs_a)
                if abs_a_floor < fall_weightless_min then fall_weightless_min = abs_a_floor end
                if fall_stage_frame_cnt >= FALL_WEIGHTLESS_FRAMES then
                    log.info("fall_det", string.format(
                        "状态: %s → %s （失重连续%d帧=%dms命中，|a|最小=%dmg ≤阈值%dmg）",
                        FALL_ST_IDLE, FALL_ST_WEIGHTLESS,
                        fall_stage_frame_cnt, fall_stage_frame_cnt*FALL_FRAME_MS,
                        fall_weightless_min, FALL_WEIGHTLESS_MAX_MG))
                    fall_state = FALL_ST_WEIGHTLESS
                    fall_stage_frame_cnt = 0
                end
            else
                -- 失重连续被打断，清零
                if fall_stage_frame_cnt > 0 then
                    fall_stage_frame_cnt = 0
                    fall_weightless_min = 10000
                end
            end
        elseif fall_state == FALL_ST_WEIGHTLESS then
            -- 【阶段② 失重结束后，600ms 窗口内找 ≥1950mg 撞击】
            fall_stage_frame_cnt = fall_stage_frame_cnt + 1
            local abs_a_floor = math.floor(abs_a)
            -- 整个 600ms 窗口都记最大 |a|，即使没达到撞击阈值，也能看到"差多少"
            if abs_a_floor > fall_impact_max then fall_impact_max = abs_a_floor end
            if abs_a >= FALL_IMPACT_MIN_MG then
                log.info("fall_det", string.format(
                    "状态: %s → %s （600ms窗口第%d帧命中撞击 |a|=%dmg ≥阈值%dmg；失重最小=%dmg）",
                    FALL_ST_WEIGHTLESS, FALL_ST_STABILIZE,
                    fall_stage_frame_cnt,
                    abs_a_floor, FALL_IMPACT_MIN_MG, fall_weightless_min))
                fall_state = FALL_ST_STABILIZE
                fall_stage_frame_cnt = 0
                -- 阶段③ 稳定帧计数清零（缓冲期结束后开始统计）
                fall_stable_in_range_cnt = 0
                fall_stable_outlier_cnt = 0
            elseif fall_stage_frame_cnt >= FALL_IMPACT_WIN_FRAMES then
                -- 600ms 窗口过了还没撞击 → 不是真跌倒，回 IDLE
                local diff = FALL_IMPACT_MIN_MG - fall_impact_max
                local hint = ""
                if fall_impact_max >= (FALL_IMPACT_MIN_MG * 0.7) and fall_impact_max < FALL_IMPACT_MIN_MG then
                    hint = string.format("  【差%dmg就够阈值，再摔狠一点！】", diff)
                elseif fall_impact_max < 1000 then
                    hint = "  【撞击太小，像是轻轻拿起没落地】"
                end
                log.info("fall_det", string.format(
                    "状态: %s → %s （600ms窗口内未找到≥%dmg撞击，窗口实际|a|最大=%dmg%s）",
                    FALL_ST_WEIGHTLESS, FALL_ST_IDLE,
                    FALL_IMPACT_MIN_MG, fall_impact_max, hint))
                fall_state = FALL_ST_IDLE
                fall_stage_frame_cnt = 0
                fall_weightless_min = 10000
                fall_impact_max = 0
            end
        elseif fall_state == FALL_ST_STABILIZE then
            -- 【阶段③ 落地稳定防抖：
            --   总时长 FALL_STABLE_TOTAL_MS = 1500ms = 150帧
            --   前 DEBOUNCE=50帧(500ms) = 物理回弹缓冲期（完全不统计，吃撞击回弹/余震）
            --   后 STAT=100帧(1000ms)  = 稳定期
            --       稳定期内累计「|a| ∈ [800,1200]mg」的帧数 ≥ FALL_STABLE_NEED_FRAMES(75) → 确认跌倒
            --       → 含义：撞击完之后，真的落地稳定在 1g 重力加速度范围了（不是继续飞/撞多段墙）
            --】
            fall_stage_frame_cnt = fall_stage_frame_cnt + 1
            local DEBOUNCE_FRAMES = math.floor(FALL_STABLE_DEBOUNCE_MS / FALL_FRAME_MS)  -- 50
            local NEED_FRAMES    = math.floor(FALL_STABLE_TOTAL_MS    / FALL_FRAME_MS)  -- 150
            local STAT_FRAMES    = NEED_FRAMES - DEBOUNCE_FRAMES                        -- 100

            if fall_stage_frame_cnt <= DEBOUNCE_FRAMES then
                -- --- 前 500ms：物理回弹缓冲期，什么都不统计 ---
                -- 缓冲期最后 1 帧打日志 + 初始化稳定计数器
                if fall_stage_frame_cnt == DEBOUNCE_FRAMES then
                    fall_stable_in_range_cnt = 0
                    fall_stable_outlier_cnt = 0
                    local ok_log, err_log = pcall(function()
                        log.info("fall_det", string.format(
                            "稳定防抖 缓冲期结束(%.1fs)，开始 %.1fs 稳定期 当前|a|=%dmg（需≥%d帧∈[%d,%d]mg）",
                            FALL_STABLE_DEBOUNCE_MS/1000.0, STAT_FRAMES*FALL_FRAME_MS/1000.0,
                            math.floor(abs_a), FALL_STABLE_NEED_FRAMES,
                            FALL_STABLE_MIN_MG, FALL_STABLE_MAX_MG))
                    end)
                    if not ok_log then
                        log.warn("fall_det", "缓冲期结束日志format失败(跳过不影响):", err_log)
                    end
                end
            else
                -- --- 500ms~1500ms：稳定期，累计在范围内/外的帧数 ---
                local abs_a_floor = math.floor(abs_a)
                if abs_a_floor >= FALL_STABLE_MIN_MG and abs_a_floor <= FALL_STABLE_MAX_MG then
                    fall_stable_in_range_cnt = fall_stable_in_range_cnt + 1
                else
                    fall_stable_outlier_cnt = fall_stable_outlier_cnt + 1
                end

                -- 稳定期第 100 帧（1s）打一条进度日志
                local stat_frames_passed = fall_stage_frame_cnt - DEBOUNCE_FRAMES
                if stat_frames_passed == 100 then
                    local pass = fall_stable_in_range_cnt >= FALL_STABLE_NEED_FRAMES
                    local ok_log, err_log = pcall(function()
                        log.info("fall_det", string.format(
                            "稳定防抖 稳定期%.1fs/%.1fs  达标帧:%d/%d(需%d)  异常帧:%d  %s",
                            STAT_FRAMES*FALL_FRAME_MS/1000.0, FALL_STABLE_TOTAL_MS/1000.0,
                            fall_stable_in_range_cnt + 0, STAT_FRAMES + 0, FALL_STABLE_NEED_FRAMES + 0,
                            fall_stable_outlier_cnt + 0,
                            pass and "OK" or "NG"))
                    end)
                    if not ok_log then
                        -- 格式挂了就用最土的字符串拼接打，不能影响状态机推进
                        log.info("fall_det", "稳定防抖 稳定期进度 达标帧="..tostring(fall_stable_in_range_cnt)
                            .."/100 需="..tostring(FALL_STABLE_NEED_FRAMES)
                            .." 异常帧="..tostring(fall_stable_outlier_cnt)
                            .." 结果="..(pass and "OK" or "NG")
                            .." | format_err="..tostring(err_log))
                    end
                end
            end

            -- 总 1.5s 到期，最终判断
            if fall_stage_frame_cnt >= NEED_FRAMES then
                local ok = (fall_stable_in_range_cnt >= FALL_STABLE_NEED_FRAMES)
                if ok then
                    fall_state = FALL_ST_CONFIRMED
                    fall_stage_frame_cnt = 0
                else
                    local diff = FALL_STABLE_NEED_FRAMES - fall_stable_in_range_cnt
                    local hint = ""
                    if fall_stable_outlier_cnt >= 40 then
                        hint = "  【异常帧过多，撞击完还在翻滚/多段碰撞→再稳一点】"
                    else
                        hint = "  【达标帧差"..tostring(diff).."，落地后动得太多/撞击太轻】"
                    end
                    local ok_log, err_log = pcall(function()
                        log.info("fall_det", string.format(
                            "状态: %s → %s （稳定期达标帧:%d/100(需%d)，异常帧:%d→%s）%s",
                            FALL_ST_STABILIZE, FALL_ST_IDLE,
                            fall_stable_in_range_cnt + 0, FALL_STABLE_NEED_FRAMES + 0,
                            fall_stable_outlier_cnt + 0, ok and "OK" or "NG", hint))
                    end)
                    if not ok_log then
                        log.info("fall_det", "稳定期失败(字符串拼接兜底):"
                            .." 达标="..tostring(fall_stable_in_range_cnt)
                            .."/100 需="..tostring(FALL_STABLE_NEED_FRAMES)
                            .." 异常="..tostring(fall_stable_outlier_cnt)
                            .." | format_err="..tostring(err_log))
                    end
                    fall_state = FALL_ST_IDLE
                    fall_stage_frame_cnt = 0
                    fall_weightless_min = 10000
                    fall_impact_max = 0
                end
            end
        end
        -- end of process_one_frame
    end

    -- 主循环：while true + sys.wait(10ms) → 100Hz
    while true do
        process_one_frame()
        sys.wait(FALL_FRAME_MS)
    end
end)

-- 停止录音
sys.subscribe("AUDIO_RECORD_DONE", function()
    sys.taskInit(function()
        log.info("stop_record", "停止录音,重新初始化陀螺仪")
        i2c.setup(i2cid,i2c_speed)
        mpu6xxx.init(i2cid)--初始化,传入i2c_id
        -- 跌倒检测：codec 录音完刚 init 完芯片，100Hz task 忽略 1 秒不读
        fall_init_ignore = FALL_INIT_IGNORE_FRAMES
        log.info("fall_det", "AUDIO_RECORD_DONE init后 跌倒检测冷却"..(FALL_INIT_IGNORE_FRAMES*FALL_FRAME_MS).."ms")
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
        -- 跌倒检测：codec 占完 I2C1 刚 init 完芯片，100Hz task 忽略 1 秒不读（避免乱码误触发）
        fall_init_ignore = FALL_INIT_IGNORE_FRAMES
        log.info("fall_det", "PLAY_DONE init后 跌倒检测冷却"..(FALL_INIT_IGNORE_FRAMES*FALL_FRAME_MS).."ms")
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
        local imu_ok = mpu6xxx.init(i2cid)
        if not imu_ok then
            log.warn("imu", "MPU6050 初始化失败（I2C未找到器件），跳过本轮读取，避免空地址调用导致VM重启")
        end
        -- 跌倒检测：首次开机 init 后，再加 1 秒冷却（和 fall_init_ignore 开机默认 2 秒叠加，共约 3 秒缓冲）
        fall_init_ignore = FALL_INIT_IGNORE_FRAMES
        sys.wait(1000)

        -- 首次也做一次「读数据 + 上报」，避免默认 30s 空窗（init 失败时整段跳过）
        if imu_ok then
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
        end   -- if imu_ok
    end

    while 1 do
        sys.wait(system_cfg.pushTime.instime*1000)   -- 之后按默认 30s 周期上报（03类型节奏不变）
        sys.publish("power_en",2,1)
        sys.wait(1000)
        i2c.setup(i2cid,i2c_speed)
        -- sys.wait(500)
        local imu_ok = mpu6xxx.init(i2cid)
        if not imu_ok then
            log.warn("imu", "MPU6050 初始化失败（I2C未找到器件），跳过本轮读取与上报")
        end
        -- 跌倒检测：每 30 秒周期性 init 后，1 秒冷却防 I2C 复位乱码误触发
        fall_init_ignore = FALL_INIT_IGNORE_FRAMES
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
        -- 六轴传感器数据（init 失败时整段跳过，防止空地址调用崩溃）
        if imu_ok then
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
        end   -- if imu_ok
    end
end)