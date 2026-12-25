local m_power_en = gpio.setup(21,0, gpio.PULLUP)
local s_power_en = gpio.setup(22,0, gpio.PULLUP)
local gps_en = gpio.setup(3,0, gpio.PULLUP)
local pa_ctrl = gpio.setup(4,0, gpio.PULLUP)

m_power_en(0)
s_power_en(1)
gps_en(1)

-- ============================================================================
-- 统一串行音频播放（解决「连续下发两条 TTS 后 codec 锁死，后续所有播报都没声音」）
-- 根因：
--   1) 原 audio_play 每次都调用 exaudio.setup() 重置 I2C1+ES8311，
--      两条间隔 <100ms 时把 Codec 寄存器写一半直接锁死，后续 setup 永远读 ES8311 ID 失败
--   2) app.audio_play / mqttfun 下发录音 / SOS / 关机播报 / 低电量播报 全都互不排队，
--      并发调用底层 audio.tts / audio.play(文件) 互相抢占，busy 分支直接 return false 静默失败
-- 修复：
--   全局 FIFO + 单 worker 顺序播放，exaudio.setup 只做 1 次，出错/超时才强制重 setup
-- ============================================================================

local AUDIO_SETUP_MODEL = "es8311"
local AUDIO_SETUP_I2C   = 1
local AUDIO_SETUP_PA    = 4
local AUDIO_SETUP_DAC   = 22
local AUDIO_MAX_QUEUE   = 16      -- 队列最多 16 条，超过丢最旧防堆积
local AUDIO_PLAY_DONE_EVT  = "__audio_app_one_done__"

local _audio_setup_done = false   -- exaudio.setup 成功过 1 次就不再重复做
local _audio_queue       = {}     -- FIFO：head=table.remove(1)   tail=table.insert

-- 工具：计算一条播放的兜底超时（等不到 playDone 就强制收尾 + 重 setup）
--   TTS： 按字符数 × 320ms（通常 5 字/秒）+ 3s 前后缓冲，最少 5s，最多 45s
--   文件：按文件字节数粗估（AMR 12.2kbps ≈ 1500B/s → 8KB≈5s）+ 3s，最少 5s，最多 90s
local function _calc_timeout(item)
    local min_t, max_t = 5000, 45000
    if item.itype == "file" then
        local size = 0
        local f = io.open(item.content or "", "rb")
        if f then size = f:seek("end") or 0 ; f:close() end
        local est = math.floor(size * 6.6) + 3000   -- 1500B/s→6.6ms/B
        if est < min_t then est = min_t end
        if est > 90000 then est = 90000 end
        return est
    else -- TTS
        local n_ch = #(item.content or "")
        local est = n_ch * 320 + 3000
        if est < min_t then est = min_t end
        if est > max_t then est = max_t end
        return est
    end
end

-- 确保 codec 已初始化（出错就重 setup，读 ID 失败最多重 2 次，不行打日志跳过）
local function _ensure_setup(tag)
    if _audio_setup_done then return true end
    local ok = false
    for i = 1, 2 do
        log.info("app_audio", string.format("[%s] 第%d次执行 exaudio.setup (es8311)", tag, i))
        ok = exaudio.setup({
            model    = AUDIO_SETUP_MODEL,
            i2c_id   = AUDIO_SETUP_I2C,
            pa_ctrl  = AUDIO_SETUP_PA,
            dac_ctrl = AUDIO_SETUP_DAC
        })
        if ok then break end
        sys.wait(100)
    end
    if ok then
        _audio_setup_done = true
        log.info("app_audio", string.format("[%s] exaudio.setup 成功，codec 就绪", tag))
    else
        log.error("app_audio", string.format("[%s] exaudio.setup 连续失败，跳过本条", tag))
    end
    return ok
end

-- 单条播放（worker 里调用，串行保证）
local function _play_one(item)
    local tag = string.format("%s#%s", item.itype,
        (item.itype=="tts" and (item.content:sub(1,16)))
         or (item.itype=="file" and (item.content or ""))
         or "unknown")

    if not _ensure_setup(tag) then
        return false
    end

    -- 包装用户的 cbfnc：无论成功/失败，最后都会发 AUDIO_PLAY_DONE_EVT 解阻塞 worker
    local user_cbfnc = item.cbfnc
    local play_cfg = {
        type    = (item.itype == "file") and 0 or 1,
        content = item.content,
        cbfnc   = function(event)
            if user_cbfnc then
                local ok2, err2 = pcall(user_cbfnc, event)
                if not ok2 then log.warn("app_audio", "用户cbfnc异常:", err2) end
            end
            if event == exaudio.PLAY_DONE then
                log.info("app_audio", string.format("[%s] 播完(PLAY_DONE)，关闭PA", tag))
                pa_ctrl(0)
            else
                log.info("app_audio", string.format("[%s] 播放事件=%s", tag, tostring(event)))
            end
            sys.publish(AUDIO_PLAY_DONE_EVT, event)
        end,
    }
    if item.priority ~= nil then play_cfg.priority = item.priority end

    -- 开 PA 再播
    pa_ctrl(1)

    local started, err = pcall(function() return exaudio.play_start(play_cfg) end)
    if (not started) or (started and err ~= true) then
        log.error("app_audio", string.format("[%s] exaudio.play_start 失败:%s  本条丢弃，下次强制重setup", tag, tostring(err)))
        pa_ctrl(0)
        _audio_setup_done = false   -- 下次播放会重新 setup 恢复 codec 死状态
        sys.publish(AUDIO_PLAY_DONE_EVT, -1)
        return false
    end

    -- 等 playDone 或兜底超时
    local to_ms = _calc_timeout(item)
    local got, rcv_evt = sys.waitUntil(AUDIO_PLAY_DONE_EVT, to_ms)
    if not got then
        log.warn("app_audio", string.format("[%s] %dms 仍未等到 PLAY_DONE，强制停止+重setup恢复", tag, to_ms))
        local sok, serr = pcall(function() return exaudio.play_stop() end)
        log.info("app_audio", "play_stop 执行结果:", sok, serr)
        pa_ctrl(0)
        _audio_setup_done = false   -- 强制下次重 setup，让 codec 恢复
        return false
    end
    return (rcv_evt == exaudio.PLAY_DONE)
end

-- ---------------- 对外：统一入口（原来的调用点 100% 兼容，不用改其他文件）---------------

-- 原全局函数（main开机/keybord关机/SOS/低电量/mqttfun TTS 全走这个，不变）
function audio_play(text)
    if type(text) ~= "string" or #text == 0 then
        log.warn("app_audio", "audio_play 收到空 text，忽略")
        return
    end
    table.insert(_audio_queue, { itype = "tts", content = text })
    -- 超过最大队列？丢最旧的（一般最先入队的时间最老），最多丢到 16 条
    while #_audio_queue > AUDIO_MAX_QUEUE do
        local dropped = table.remove(_audio_queue, 1)
        log.warn("app_audio", "队列已满("..tostring(#_audio_queue+1)..")，丢弃最旧:",
            dropped and dropped.itype, (dropped and dropped.content) and dropped.content:sub(1,20) or "")
    end
    sys.publish("__audio_queue_wake__")
end

-- 新增：播放本地 amr 文件（给 mqttfun 下发录音 playDownloadedAudio 用，替代原本直接 exaudio.play_start(type=0)）
function audio_play_file(path, opt_cbfnc)
    if type(path) ~= "string" or #path == 0 then
        log.warn("app_audio", "audio_play_file 收到空 path，忽略")
        return
    end
    table.insert(_audio_queue, { itype = "file", content = path, cbfnc = opt_cbfnc })
    while #_audio_queue > AUDIO_MAX_QUEUE do
        local dropped = table.remove(_audio_queue, 1)
        log.warn("app_audio", "队列已满，丢弃最旧文件播放:", dropped and dropped.content)
    end
    sys.publish("__audio_queue_wake__")
end

-- ---------------- 单 worker：永远只跑一个 task，顺序取队列播放 -----------------------
sys.taskInit(function()
    log.info("app_audio", "串行播放worker已启动，队列上限:", AUDIO_MAX_QUEUE)
    while true do
        if #_audio_queue == 0 then
            -- 没数据就挂起等
            sys.waitUntil("__audio_queue_wake__", 1000)
        else
            local item = table.remove(_audio_queue, 1)
            log.info("app_audio", string.format("取出[%s] 队列余%d条，开始播放", item.itype, #_audio_queue))
            -- 包一层 pcall，任何单条异常都不影响 worker 下一条
            local wok, werr = pcall(_play_one, item)
            if not wok then
                log.error("app_audio", "_play_one 异常:", werr, "，丢弃本条并重setup")
                _audio_setup_done = false
                pa_ctrl(0)
            end
        end
    end
end)


function voice_set()
    s_power_en(1)
    -- 音量默认值60已在exaudio.lua中设置
    log.info("传感器外设电源已开启")
end

sys.subscribe("power_en", function(id,state)
    if id == 1 then
        if state == 1 then
            log.info("开启wifi外设电源")
            m_power_en(1)
        else
            log.info("关闭wifi外设电源")
            m_power_en(0)
        end
    elseif id == 2 then
        if state == 1 then
            log.info("开启传感器外设电源")
            s_power_en(1)
        else
            log.info("关闭传感器外设电源")
            s_power_en(0)
        end
    end

end)

return {
    audio_play      = audio_play,
    audio_play_file = audio_play_file,   -- 导出，给 mqttfun 下发录音用
    voice_set       = voice_set
}
