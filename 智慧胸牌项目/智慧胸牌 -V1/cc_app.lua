-- VoLTE 通话模块：呼入自动接听 + 主动拨号
--   1、复用 main.lua 中已完成的 exaudio.setup（ES8311, i2c_id=1, pa_ctrl=160, dac_ctrl=18）
--      本模块不再重复初始化音频，避免 I2S/PA 被双重控制
--   2、等待移动网就绪（CC_IND=READY）后再 cc.init(0)
--   3、来电 INCOMINGCALL 每响一次触发一次；响铃累计 N 次后停掉 TTS 并自动接听
--   4、主动拨号：三个号码按优先级 1/2/3 依次拨打，前一个打不通自动拨下一个
--      AT+CALNUMBERSET=号码,优先级 添加/修改，AT+CALNUMDEL=优先级 删除
--   5、对方挂断或主动挂断均能正确收尾并重置计数器

-- 响铃多少声后自动接听
local ANSWER_RING_COUNT = 2

if not cc then
    log.error("CALL", "当前固件不支持 cc 库，需烧录带 VoLTE 的固件")
    return
end

-- 三个拨号号码，按优先级 1/2/3 依次拨打，空字符串表示该优先级未设置
-- fskv key：cc_num_1 / cc_num_2 / cc_num_3
local numbers = {"", "", ""}
local dial_number = ""   -- 兼容旧代码：等于 numbers[1]

local function load_numbers()
    if not fskv then return end
    fskv.init()
    for i = 1, 3 do
        local v = fskv.get("cc_num_" .. i)
        if type(v) == "string" and #v > 0 then
            numbers[i] = v
        end
    end
    -- 兼容旧版本的两个 key，自动迁移成优先级 1 / 2
    if #numbers[1] == 0 then
        local old = fskv.get("cc_dial_number")
        if type(old) == "string" and #old > 0 then numbers[1] = old end
    end
    if #numbers[2] == 0 then
        local old = fskv.get("cc_backup_number")
        if type(old) == "string" and #old > 0 then numbers[2] = old end
    end
    dial_number = numbers[1]
    log.info("CALL", "号码优先级 1/2/3:", numbers[1], numbers[2], numbers[3])
end

load_numbers()

local cc_ready = false
local in_call = false
local ring_count = 0
local is_outgoing = false   -- 标记当前是主动呼出（用于 CONNECTED 状态判断）
local outgoing_timeout_timer = nil   -- 主动拨号超时兜底（对方不接一直响时强制挂断）
local is_terminating = false   -- 防止 hangUp 触发 HANGUP_CALL_DONE 回调再次 hangUp 无限循环
local dial_prio = nil          -- 当前正在拨的优先级（1/2/3），nil=不在呼出
local switch_timer = nil       -- 前一个号码失败后延迟拨下一个的定时器
local _dial_priority           -- 前置声明，_fail_outgoing 里要调用

-- 白名单开关：默认开启，只有三个拨号号码（优先级1/2/3）能呼入
-- fskv key：cc_whitelist，值 1=开 0=关
local whitelist_on = true
if fskv then
    fskv.init()
    local saved = fskv.get("cc_whitelist")
    if type(saved) == "number" then whitelist_on = saved == 1 end
end

-- 统一收尾：任何终止状态都主动 hangUp 清电话栈，防止卡中间态
local function _terminate_call(reason)
    if is_terminating then
        return   -- 已经在走终止流程了，不再重复 hangUp（会引起事件风暴）
    end
    is_terminating = true
    log.info("CALL", "收尾:", reason)
    in_call = false
    ring_count = 0
    is_outgoing = false
    dial_prio = nil
    if outgoing_timeout_timer then
        sys.timerStop(outgoing_timeout_timer)
        outgoing_timeout_timer = nil
    end
    -- 主动 hangUp 清栈，不管是对方先挂还是我们这边状态异常
    pcall(function() cc.hangUp(0) end)
    -- 500ms 后复位，允许下次通话正常走终止流程
    sys.timerStart(function() is_terminating = false end, 500)
end

-- 找下一个有号码的优先级；都没有返回 nil
local function next_number(from_prio)
    for i = from_prio + 1, 3 do
        if numbers[i] and #numbers[i] > 0 then
            return i, numbers[i]
        end
    end
    return nil
end

-- 呼出未接通就失败：按优先级自动改拨下一个号码
local function _fail_outgoing(reason)
    local prio = dial_prio
    dial_prio = nil
    _terminate_call(reason)
    local nprio, nnum = nil, nil
    if prio then
        nprio, nnum = next_number(prio)
    end
    if nprio then
        log.warn("CALL", "优先级" .. prio .. "未接通，1.5 秒后改拨优先级" .. nprio .. ":", nnum)
        if switch_timer then sys.timerStop(switch_timer) end
        switch_timer = sys.timerStart(function()
            switch_timer = nil
            sys.taskInit(function()
                if _dial_priority then
                    _dial_priority(nprio, nnum)
                end
            end)
        end, 1500)
    else
        log.warn("CALL", "没有更多号码可拨，呼叫结束:", reason)
        if app and app.audio_play then
            app.audio_play("所有号码未接通")
        end
    end
end

sys.subscribe("CC_IND", function(status)
    log.info("CALL", "CC状态", status)

    if status == "READY" then
        cc_ready = true
        log.info("CALL", "电话栈就绪")

    elseif status == "INCOMINGCALL" then
        ring_count = ring_count + 1
        is_outgoing = false
        local incoming_num = cc.lastNum() or ""
        log.info("CALL", "来电", incoming_num, "响铃", ring_count, "/", ANSWER_RING_COUNT)

        -- 白名单过滤：开关开启时，只有三个拨号号码能呼入；三个号码全空时也全部拒接
        if whitelist_on then
            local in_whitelist = false
            for i = 1, 3 do
                if numbers[i] and #numbers[i] > 0 and numbers[i] == incoming_num then
                    in_whitelist = true
                    break
                end
            end
            if not in_whitelist then
                log.warn("CALL", "陌生号码来电，拒接:", incoming_num)
                cc.hangUp(0)
                ring_count = 0
                return
            end
        end

        if ring_count >= ANSWER_RING_COUNT then
            if not exaudio.is_end() then
                exaudio.play_stop({type = 1})
            end
            log.info("CALL", "响铃", ANSWER_RING_COUNT, "声，自动接听")
            ring_count = 0
            cc.accept(0)
        end

    elseif status == "ANSWER_CALL_DONE" then
        log.info("CALL", "接听完成")

    elseif status == "CONNECTED" then
        in_call = true
        dial_prio = nil   -- 已接通，不再继续拨下一个号码
        if is_outgoing then
            -- 呼出接通，停掉兜底超时 timer
            if outgoing_timeout_timer then
                sys.timerStop(outgoing_timeout_timer)
                outgoing_timeout_timer = nil
            end
            log.info("CALL", "呼出已接通", "通话质量", cc.quality())
        else
            log.info("CALL", "来电已接通", "通话质量", cc.quality())
        end

    elseif status == "SPEECH_START" then
        in_call = true
        dial_prio = nil   -- 语音已建立，算接通
        log.info("CALL", "通话已建立，通话质量", cc.quality())

    elseif status == "PLAY" then
        -- 振铃开始（cc.play_tone），内部状态，不处理

    elseif status == "DISCONNECTED" or status == "HANGUP_CALL_DONE" then
        -- 呼出且从未接通就断开 → 算呼叫失败，自动改拨下一个优先级
        local failed_outgoing = is_outgoing and not in_call and dial_prio ~= nil
        -- 来电接通后对方挂断 → 播个短提示
        local incoming_hangup = (not is_outgoing) and in_call
        if in_call or is_outgoing then
            log.info("CALL", "通话结束", cc.lastNum())
        end
        if incoming_hangup and app and app.audio_play then
            app.audio_play("通话结束")
        end
        if failed_outgoing then
            _fail_outgoing(status)
        else
            _terminate_call(status)
        end

    elseif status == "MAKE_CALL_FAILED" then
        if dial_prio then
            _fail_outgoing(status)
        else
            log.warn("CALL", "呼叫失败")
            _terminate_call(status)
        end
    end
end)

sys.taskInit(function()
    -- 等待移动网就绪（CC_READY）
    while not cc_ready do
        sys.wait(200)
    end
    cc.init(0)
    log.info("CALL", "通话功能初始化完成，来电自动接听，号码 1/2/3:", numbers[1], numbers[2], numbers[3])
end)

-- ============================ 主动拨号 ============================

-- 真正下发拨号：prio=优先级，number=号码
_dial_priority = function(prio, number)
    if not number or #number == 0 then
        log.error("CALL", "拨号号为空")
        return false
    end
    if not cc_ready then
        log.error("CALL", "电话栈未就绪，无法拨号")
        return false
    end
    -- 正在通话中：先挂断
    if cc.quality and cc.quality() > 0 then
        log.info("CALL", "通话中，先挂断再拨")
        cc.hangUp(0)
        sys.wait(500)
    end
    -- 正在播报：停掉再拨
    if not exaudio.is_end() then
        exaudio.play_stop({type = 1})
        sys.wait(200)
    end
    -- 备用号码：拨号前播一个极短提示，拨号请求紧接着发出
    if prio > 1 and app and app.audio_play then
        app.audio_play("正在拨打备用电话")
        sys.wait(200)   -- 等 PA 打开，立刻发拨号请求（不等播报播完）
    end
    log.info("CALL", "开始拨号:", number, "优先级", prio)
    is_outgoing = true
    in_call = false
    ring_count = 0
    dial_prio = prio
    -- 兜底：拨号后 30 秒还没接通也没结束，强制 hangUp 清栈（对方不接一直响也会被掐掉）
    if outgoing_timeout_timer then sys.timerStop(outgoing_timeout_timer) end
    outgoing_timeout_timer = sys.timerStart(function()
        if is_outgoing and not in_call then
            log.warn("CALL", "拨号超时30秒，强制挂断")
            _fail_outgoing("OUTGOING_TIMEOUT")
        end
    end, 30000)
    local ok = cc.dial(0, number)
    if not ok then
        log.error("CALL", "cc.dial 调用失败")
        _fail_outgoing("DIAL_API_FAIL")
    end
    return ok
end

-- 对外暴露：按优先级 1→2→3 依次拨打，前一个打不通自动拨下一个
function dial_to()
    for i = 1, 3 do
        if numbers[i] and #numbers[i] > 0 then
            return _dial_priority(i, numbers[i])
        end
    end
    log.error("CALL", "没有可拨打的号码，请先用 AT+CALNUMBERSET=号码,优先级 设置")
    return false
end

-- 添加/修改号码：number=号码，prio=优先级 1/2/3
function set_number(number, prio)
    prio = tonumber(prio) or 1
    if type(number) ~= "string" or #number == 0 then
        return false
    end
    if prio < 1 or prio > 3 then
        return false
    end
    numbers[prio] = number
    if prio == 1 then dial_number = number end
    if fskv then
        fskv.init()
        fskv.set("cc_num_" .. prio, number)
    end
    log.info("CALL", "优先级" .. prio .. "号码已更新:", number)
    return true
end

-- 删除号码：prio=优先级 1/2/3
function del_number(prio)
    prio = tonumber(prio)
    if not prio or prio < 1 or prio > 3 then
        return false
    end
    numbers[prio] = ""
    if prio == 1 then dial_number = "" end
    if fskv then
        fskv.init()
        if fskv.del then
            fskv.del("cc_num_" .. prio)
        else
            fskv.set("cc_num_" .. prio, "")
        end
    end
    log.info("CALL", "优先级" .. prio .. "号码已删除")
    return true
end

-- 控制白名单开关：true=开（只接三个拨号号码），false=关（全部自动接听）
function set_whitelist(on)
    whitelist_on = on and true or false
    if fskv then
        fskv.init()
        fskv.set("cc_whitelist", whitelist_on and 1 or 0)
    end
    log.info("CALL", "白名单开关:", whitelist_on and "开" or "关")
    return true   -- 供 AT 指令回复成功/失败（EE,0/5,WHITELISTSET），无返回值会被误判为失败
end

return {
    dial_to            = dial_to,
    set_number         = set_number,
    del_number         = del_number,
    get_numbers        = function() return numbers end,
    set_whitelist      = set_whitelist,
    get_whitelist      = function() return whitelist_on end,
    -- 兼容旧接口
    set_dial_number    = function(number) return set_number(number, 1) end,
    get_dial_number    = function() return numbers[1] end
}
