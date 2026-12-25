-- =====================================================================
-- 近电报警检测（JW0858 + Air700ECH ADC0）
--   硬件接线：
--     · JW0858 FIN 脚 → Air700ECH ADC0 引脚
--     · JW0858 GND   → Air700ECH GND（必须共地，否则 ADC 读不准）
--   信号特性（用户提供，情况 A）：
--     · 未靠近高压 → ADC0 输出恒为 0V（实测 ADC 值 < 20mV 噪声）
--     · 靠近高压   → ADC0 输出 0V ~ 3.3V 波动（JW0858 FIN 感应频率 47~300Hz）
--   检测策略（严格按用户指定）：
--     · 调度：每 3 秒一轮，1 秒采样检测期 + 2 秒休眠（占空比 33% 省电）
--     · 1 秒采样窗口：1kHz 采样（sys.wait(1) × 1000 次）
--     · 状态切换规则：
--         未靠近 → 靠近：采样窗口内「任意 1 个采样点 ≥ 50mV」→ 立刻切（报警优先）
--         靠近 → 未靠近：采样窗口内「全部 1000 个点均 < 50mV」→ 才切（必须连续 1 秒全 0）
--   语音报警策略（防喇叭长播烧坏，与 flashled.lua 低电量同风格）：
--     · 首次命中靠近 → 立刻播「有电危险，请注意安全」
--     · 保持靠近状态 → 每 60 秒最多播 1 次
--     · 恢复安全（靠近→未靠近）→ 播 1 次「已远离高压」（可通过 ENABLE_SAFE_AUDIO 关闭）
-- =====================================================================

local MODULE_TAG = "electric"        -- 日志 tag
local ADC_CH       = 0               -- Air700ECH 通用 ADC0（用户接 JW0858 FIN）
-- ============================================================
-- 用户调参区（现场改这 4 个就行，其它别动）
-- ============================================================
local ADC_THRESHOLD_MV       = 50     -- ★ "有电压"阈值（mV）：50mV = ADC 噪声20mV的2.5倍余量，现场误报多就升100/150，漏报降30
local DETECT_PERIOD_MS       = 3000   -- ★ 检测节奏：每 3 秒 1 轮（1 秒采样 + 2 秒休眠）
local SAMPLE_WINDOW_MS       = 1000   -- ★ 每轮采样时长：1 秒（解除报警需连续 1s 全 < 阈值）
local VOICE_PERIOD_S         = 30     -- ★ 语音播报节奏：每 30 秒到点时 → 若当前状态=DANGER 就播 1 次（用户指定：不立刻报）
local ENABLE_SAFE_AUDIO      = false   -- ★ 恢复安全时是否播"已远离高压"（是=true / 否=false），与 30s 节拍独立
-- ============================================================
-- 内部状态变量
-- ============================================================
local state = "SAFE"          -- SAFE = 未靠近 / DANGER = 靠近
local state_danger_rounds = 0 -- 连续命中 DANGER 的轮数（调试用）
local state_safe_rounds   = 0 -- 连续命中 SAFE   的轮数（调试用）
local round_cnt            = 0 -- 总轮次（日志用）

-- ============================================================
-- ADC 初始化（必须 adc.setRange 在前 adc.open 在后！见 luat_lib_adc.c L57）
--   JW0858 最高 3.3V → 开内部分压 → 量程 0~3.8V（ADC_RANGE_MAX）
--   若误设 ADC_RANGE_MIN（0~1.2V）→ 3.3V 会被顶满，读成 1200mV 平线，永远检测不到波动
-- ============================================================
if adc and adc.setRange then
    adc.setRange(adc.ADC_RANGE_MAX)
    log.info(MODULE_TAG, "ADC0 量程已设 ADC_RANGE_MAX（开启内部分压 → 0~3.8V，适配 JW0858 0~3.3V）")
end
local _adc_open_ok = adc and adc.open(ADC_CH)
log.info(MODULE_TAG, "ADC0 通道打开结果:", tostring(_adc_open_ok and true or false))
if not _adc_open_ok then
    log.error(MODULE_TAG, "★★★ ADC0 打开失败！请检查引脚复用/固件是否启用通用ADC ★★★")
end

-- ============================================================
-- 语音播报工具函数（pcall 包一层，app 模块加载异常也不挂 VM）
-- ============================================================
local function safe_audio(text, tag_log)
    if _G.app and type(_G.app.audio_play) == "function" then
        local ok, err = pcall(_G.app.audio_play, text)
        if ok then
            log.info(MODULE_TAG, "语音播报[" .. tag_log .. "]已提交:" .. text)
        else
            log.warn(MODULE_TAG, "语音播报[" .. tag_log .. "]异常:", tostring(err))
        end
    else
        log.warn(MODULE_TAG, "语音播报跳过：_G.app.audio_play 不存在（模块未加载?）")
    end
end

-- ============================================================
-- 主检测 Task：每 DETECT_PERIOD_MS=3s 一轮
-- ============================================================
sys.taskInit(function()
    -- 开机延迟 5s 再启动：等 MQTT 连网 + ES8311 初始化 + MPU6050 初始化（避免 I2C/音频抢占 ADC 读数异常）
    sys.wait(5000)
    log.info(MODULE_TAG, "近电检测启动 | 阈值:" .. ADC_THRESHOLD_MV .. "mV | 每3s采1s(1000点) | 解除条件:连续1s全<阈值")

    while true do
        round_cnt = round_cnt + 1

        -- ----------------------------------------------------------------
        -- Step 1：1 秒采样期（SAMPLE_WINDOW_MS=1000ms）→ 1kHz = 1000 个采样点
        -- ----------------------------------------------------------------
        local peak_mv       = 0      -- 本窗口最大电压（mV）
        local over_cnt      = 0      -- 本窗口内 ≥ 阈值 的采样点数
        local over_flag     = false  -- 本窗口是否出现过 ≥ 阈值（true = 本轮有电压）
        local all_below     = true   -- 本窗口是否全 < 阈值（true = 本轮无电压 / 连续 1s 全 0）
        local adc_err_cnt   = 0      -- ADC 读取失败次数（-1 错误）

        for _ = 1, SAMPLE_WINDOW_MS do  -- 1000 次 × 1ms = 1s
            if _adc_open_ok then
                local mv = adc.get(ADC_CH)
                if mv < 0 then
                    adc_err_cnt = adc_err_cnt + 1
                else
                    -- 正常采样
                    if mv > peak_mv then peak_mv = mv end
                    if mv >= ADC_THRESHOLD_MV then
                        over_cnt  = over_cnt + 1
                        over_flag = true
                        all_below = false          -- 只要有 1 个点过阈值 → 就不是"全0窗口"
                    end
                end
            end
            sys.wait(1)  -- 1kHz 采样节拍（跌倒检测 imu.lua 同节奏稳定运行）
        end

        -- ----------------------------------------------------------------
        -- Step 2：按用户指定规则切换状态
        --   规则 1：出现过 ≥ 阈值（over_flag=true）→ 立刻判 DANGER 靠近
        --   规则 2：整 1s 窗口全 < 阈值（all_below=true）→ 才判 SAFE 未靠近
        --   （休眠 2 秒期间不采样、也不切状态，保持上一轮判定结果）
        -- ----------------------------------------------------------------
        local round_result = "无电压"
        if over_flag then
            round_result = "有电压"
            -- SAFE → DANGER：立刻切状态（报警优先级最高），但【不立刻播语音】
            --   语音播报严格按 30 秒节拍走：只在 VOICE_PERIOD_S 定时器到点时若 state==DANGER 才播
            if state == "SAFE" then
                state = "DANGER"
                state_danger_rounds = 1
                state_safe_rounds   = 0
                log.warn(MODULE_TAG, string.format(
                    "★★★ 状态变更: SAFE → DANGER（近电命中！轮次#%d | 峰值:%dmV | 过阈点数:%d/1000）★★★ 语音按30s节拍播报",
                    round_cnt, peak_mv, over_cnt))
            else
                state_danger_rounds = state_danger_rounds + 1
            end
        elseif all_below then
            round_result = "无电压(全窗口<阈值)"
            -- DANGER → SAFE：必须整 1s 全 < 阈值（满足用户"连续1s一直是0V才判未靠近"）
            if state == "DANGER" then
                state = "SAFE"
                state_safe_rounds = 1
                state_danger_rounds = 0
                log.warn(MODULE_TAG, string.format(
                    "★★★ 状态变更: DANGER → SAFE（已远离高压，连续1s无电压 | 轮次#%d | 峰值:%dmV）★★★",
                    round_cnt, peak_mv))
                if ENABLE_SAFE_AUDIO then
                    safe_audio("已远离高压", "恢复安全")
                end
            else
                state_safe_rounds = state_safe_rounds + 1
            end
        else
            -- 理论上 over_flag=false 且 all_below=false 不会同时出现（逻辑互斥），留个保险
            round_result = "无电压(保险分支)"
            if state == "DANGER" then state_danger_rounds = state_danger_rounds + 1
            else state_safe_rounds = state_safe_rounds + 1 end
        end

        -- ----------------------------------------------------------------
        -- Step 3：每轮 1 行 summary 日志（现场调参一眼看懂）
        -- ----------------------------------------------------------------
        local state_log = string.format(
            "状态:%s(%s)",
            state,
            (state == "DANGER" and ("持续" .. state_danger_rounds .. "轮") or ("安全" .. state_safe_rounds .. "轮"))
        )
        local err_log = (adc_err_cnt > 0) and (" | ADC错误:" .. adc_err_cnt .. "次") or ""
        log.info(MODULE_TAG, string.format(
            "轮次#%d 采样1s | 峰值:%4dmV | 过阈:%4d/1000 | 本轮结果:%s | %s%s",
            round_cnt, peak_mv, over_cnt, round_result, state_log, err_log))

        -- ----------------------------------------------------------------
        -- Step 4：2 秒休眠期（3s 一轮 - 1s 采样 = 2s 休眠，省电省 CPU）
        -- ----------------------------------------------------------------
        sys.wait(DETECT_PERIOD_MS - SAMPLE_WINDOW_MS)
    end
end)

-- ============================================================
-- 【用户指定】独立 30 秒节拍语音播报定时器
--   · 与检测 Task 完全解耦，不管状态什么时候变化，只认"到点这一刻的状态快照"
--   · state == DANGER（有近电）→ 播「有电危险，请注意安全」
--   · state == SAFE  （无近电）→ 什么都不做，静默跳过
--   · 不记录上次播报时间、不做防抖——严格按 30 秒节奏一次一查
-- ============================================================
sys.timerLoopStart(function()
    if state == "DANGER" then
        log.info(MODULE_TAG, string.format(
            "[30s节拍到点检查] 当前状态=DANGER（持续%d轮≈%ds）→ 提交语音播报",
            state_danger_rounds, state_danger_rounds * 3))
        safe_audio("您已进入高压电区域，请注意安全", "30s节拍")
    else
        -- 到点是 SAFE，严格按用户要求"没有就不报"，只打一条 trace 日志方便现场确认节拍没卡死
        log.info(MODULE_TAG, string.format(
            "[30s节拍到点检查] 当前状态=SAFE（连续%d轮≈%ds无电压）→ 跳过播报",
            state_safe_rounds, state_safe_rounds * 3))
    end
end, VOICE_PERIOD_S * 1000)
-- 启动日志：现场一眼就知道 30s 定时器有没有注册成功
log.info(MODULE_TAG, string.format(
    "语音播报节拍定时器已启动：每 %d 秒到点检查一次 state，DANGER 就播/SAFE 就跳过",
    VOICE_PERIOD_S))

-- ============================================================
-- 对外状态接口（供未来 MQTT 上报类型使用，暂不主动调用）
--   例：if electric_detector_state()=="DANGER" then 上报TYPE=XX end
-- ============================================================
function electric_detector_state()
    return state
end
