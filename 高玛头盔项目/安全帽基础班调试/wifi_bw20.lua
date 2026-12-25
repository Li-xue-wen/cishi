-- =====================================================================
-- Ai-WB2-13（WiFi+BLE 二合一模块）驱动
--   硬件说明：
--     · UART1 接主控，波特率 115200 8N1（硬件已拉通，无 GPIO 软件使能）
--     · 同一时刻仅支持一种扫描模式：WiFi  或  蓝牙（用户要求）
--   AT 命令：
--     WiFi 扫描 → AT+WSCAN    蓝牙扫描 → AT+BLESCAN
--   上报（04/05 两种类型）共用同一个扫描间隔 SCANTIMESET（用户要求）
-- =====================================================================

_G.uartid = 1                         -- 串口 id（和旧代码兼容，全局提供给 mqttfun 写调试 AT 用）
local lastSendUtc = os.time()
local scanId      = nil               -- 扫描周期定时器句柄（模块级，切模式/间隔时 stop 重开）

-- ============================================================
-- 【开机 AT 探活】最简单实现：开机 4s 后发 "AT\r\n"，死等 2s，期间收到任何含"OK"的数据就算正常
--   不使用 sys.waitUntil / 事件 / 正则 / 3层匹配 / 返回值兼容等复杂机制（避免各种固件差异坑）
--   只有 2 个模块级变量 + 1 个死等 sys.wait(2000)
-- ============================================================
local at_probe_in_progress = false   -- 探活期间：屏蔽解析器，避免 AT/OK 被当成扫描数据
local at_probe_got_ok     = false    -- 探活结果：2s 内有没有看到"OK"这俩字符

-- ============================================================
-- UART 初始化（Ai-WB2-13：115200, 8N1, LSB, 缓冲 4096B）
-- ============================================================
local result = uart.setup(
    uartid,        -- 串口 id
    115200,        -- 波特率
    8,             -- 数据位
    1,             -- 停止位
    uart.NONE,     -- 校验位
    uart.LSB,      -- 大小端
    4096           -- 接收缓冲区
)
log.info("wifi_bw20", "UART"..tostring(uartid).." 初始化结果:", tostring(result))


-- ============================================================
-- 工具函数 1：当前标准 scanMode → 扫描 AT 命令
--   WIFI_SCAN  → AT+WSCAN\r\n    （TYPE=04 WiFi 扫描上报）
--   BT_SCAN    → AT+BLESCAN\r\n  （TYPE=05 蓝牙扫描上报）
--   其它非法默认 → AT+BLESCAN\r\n
-- ============================================================
local function getScanCmd(stdMode)
    local m = tostring(stdMode or "BT_SCAN"):upper()
    if m == "WIFI_SCAN" or m == "WIFI" or m == "1" then
        return "AT+WSCAN\r\n"
    end
    -- BT/BLE/BT_SCAN/2 全部走 BLESCAN，非法也走 BLE 保底
    return "AT+BLESCAN\r\n"
end


-- ============================================================
-- 工具函数 2：按当前 system_cfg.pushTime.scanMode / scanTime
--            停止旧定时器 → 按配置重新启动周期扫描定时器
--   调用时机：
--     · 开机 4s 后初始化一次（等 fskv 恢复配置）
--     · SCANTIMESET 下发（savePushTime 会 publish "wifiscan"）
--     · SCANMODESET 下发（savePushTime 会 publish "wifiscan"）
-- ============================================================
local function restart_scan_timer()
    -- ① 先停旧定时器（如果有）
    if scanId then
        sys.timerStop(scanId)
        scanId = nil
        log.debug("wifi_bw20", "已停止旧扫描定时器")
    end

    -- ② 取当前配置（scanMode/scanTime 由 system_cfg savePushTime / fskv 保证一致）
    if not (system_cfg and system_cfg.pushTime) then
        log.warn("wifi_bw20", "restart_scan_timer：system_cfg.pushTime 未就绪，跳过")
        return
    end
    local cfg = system_cfg.pushTime
    local mode = tostring(cfg.scanMode or "BT_SCAN"):upper()
    local interval = tonumber(cfg.scanTime or 0) or 0

    -- ③ scanTime == 0 → 用户明确说不上报，直接 return 不启动定时器
    if not interval or interval <= 0 then
        log.info("wifi_bw20", string.format(
            "scanTime=%s，扫描上报已关闭（不启动定时器）", tostring(interval)))
        return
    end
    -- ④ 范围兜底：0~300s（AT+SCANTIMESET 下发时已校验，这里是开机 fskv 读坏数据的保险）
    if interval > 300 then interval = 300 end

    local cmd = getScanCmd(mode)
    local cmd_display = cmd:gsub("[\r\n]", "")
    -- 启动前先清空接收缓冲区
    local clear_cnt = 0
    while true do
        local s = uart.read(uartid, 1024)
        if not s or #s == 0 then break end
        clear_cnt = clear_cnt + #s
    end
    if clear_cnt > 0 then
        log.debug("wifi_bw20", string.format("本轮扫描前清空UART残留 %d 字节", clear_cnt))
    end

    -- ============================================================
    -- ★ 用 sys.taskInit + while true 替代 timerLoopStart（关键：中间要 sys.wait(500)）
    --   timerLoopStart 的回调里不能调用 sys.wait（会报 yield outside coroutine）
    --   所以改成独立 task，每次循环先等 interval 秒，再按模式发命令（可带 wait）
    -- ============================================================
    -- 先停旧 task（如果有）：用句柄表方式，通过 sys.timerStop 同一个标志，或者直接靠 scanId 记录
    if scanId then
        -- 旧版本是 timerLoopStart 句柄，这里直接停掉，避免两套定时器同时跑
        sys.timerStop(scanId)
        scanId = nil
    end

    -- 用模块级 flag 控制 task 退出（restart 时置 false，下一轮循环会自己退出）
    -- （每次 restart_scan_timer 都会给 _scan_task_running 重新赋值 false）
    if _scan_task_running then _scan_task_running = false end
    _G._wifi_bw20_scan_ver = (_G._wifi_bw20_scan_ver or 0) + 1
    local my_ver = _G._wifi_bw20_scan_ver   -- 当前 task 的版本号，重启后新版本号会让旧 task 自动退出

    sys.taskInit(function()
        log.info("wifi_bw20", string.format("扫描task启动(ver=%d) |模式=%s |间隔=%ds", my_ver, mode, interval))
        -- 第一轮先等 interval 秒（和之前 timerLoopStart 行为一致，不立刻发）
        sys.wait(interval * 1000)
        while true do
            -- 版本号不一致 → 说明已经 restart 过了，旧 task 立刻退出，避免重复发命令
            if _G._wifi_bw20_scan_ver ~= my_ver then
                log.info("wifi_bw20", string.format("旧扫描task(ver=%d)退出（当前ver=%d）", my_ver, _G._wifi_bw20_scan_ver))
                return
            end

            -- 每次写之前都清接收缓冲区
            while true do
                local s = uart.read(uartid, 1024)
                if not s or #s == 0 then break end
            end

            if mode == "BT_SCAN" then
                -- ============================================================
                -- 用户确认：开机 AT 探活阶段已经发过一次 AT+BLEMODE=1（且回 OK）
                --   一次初始化就够了，之后每轮扫描**直接发 AT+BLESCAN** 就行
                --   不用再重复 BLEMODE=1，也不用等 500ms
                -- ============================================================
                local w = uart.write(uartid, cmd)
                log.debug("wifi_bw20", string.format(
                    "BT扫描 写AT:%q（实际写入%d字节）",
                    cmd_display, tonumber(w) or 0))
            else
                -- WiFi 模式直接发 1 条
                local w = uart.write(uartid, cmd)
                log.debug("wifi_bw20", string.format(
                    "WiFi扫描 写AT:%q（实际写入%d字节）",
                    cmd_display, tonumber(w) or 0))
            end

            -- 下一轮等 interval 秒
            sys.wait(interval * 1000)
        end
    end)
    -- scanId 这里不再存 timer 句柄，存版本号当句柄用（stop 时只要 +1 版本号旧 task 就退出）
    scanId = my_ver

    log.info("wifi_bw20", string.format(
        "扫描定时器已启动 |模式=%s |命令=%s |间隔=%ds |task_ver=%s",
        mode,
        cmd_display,                          -- 开机已做过 BLEMODE=1 初始化，这里只剩扫描命令
        interval,
        tostring(scanId)))
end


-- =====================================================================
-- 【解析 WiFi 扫描结果】→ 调用 protocols.pushWifiScan → MQTT 上报 TYPE=04
--   Ai-WB2-13 实际 WSCAN 返回（用户提供样例，CSV 6 列）：
--       +WSCAN:index,SSID,CH,SECURITY,RSSI,BSSID
--       1,tianxin,12,WPA Enterprise,-75,88:25:93:f6:68:e6
--       ...
--       18,鎵撳嵃鏈?,1,WPA/WPA2,-73,02:59:4c:49:54:4f   ← SSID含中文乱码，可能混逗号
--       +EVENT:WIFI_SCAN_DONE
--       OK
--   解析策略（鲁棒，SSID 含逗号也不怕）：
--     按 \r\n 切行 → 每行按 "," split → **只校验每行最后 2 列**
--       倒数第 1 列 = BSSID（必须是 6 字节 MAC，冒号分隔）
--       倒数第 2 列 = RSSI（必须是数字，取值合理 -100 ~ -10 dBm）
--   上报限制（用户指定）：
--     ★ 仅上报扫描结果的前 7 台设备（按返回顺序，不做 RSSI 排序）
--     ★ reqWifi 字典也只保留前 7 台，与上报保持一致
--   上报格式（完全不动，保持原 pushDataProtocols("04", "BSSID,RSSI,BSSID,RSSI,...")）：
--     @Helmet,IMEI,04,88:25:93:f6:68:e6,-75,f4:fb:b8:c0:bb:2c,-81,...,CRC32_HEX*
-- =====================================================================
local lbsPush = false   -- LBS 辅助定位标志（预留，历史代码保留，不影响 04/05 上报）
local MAX_REPORT_DEV   = 7   -- ★ 用户指定：04/05 类型扫描结果只上报前7个设备

-- MAC 正则：6 字节冒号分隔，严格 17 字符（防止误匹配 SSID 里含冒号的内容）
local MAC_WIFI_REGEX = "^([0-9A-Fa-f][0-9A-Fa-f]):"
                         .."([0-9A-Fa-f][0-9A-Fa-f]):"
                         .."([0-9A-Fa-f][0-9A-Fa-f]):"
                         .."([0-9A-Fa-f][0-9A-Fa-f]):"
                         .."([0-9A-Fa-f][0-9A-Fa-f]):"
                         .."([0-9A-Fa-f][0-9A-Fa-f])$"

function parseWifiData(scanRes)
    local result = {}
    local reqWifi = {}
    local totalScanned = 0   -- 本次扫描实际解析到的设备数（含截断没上报的）

    -- ① 按行切分（兼容 \r\n / \n）
    for rawLine in string.gmatch(tostring(scanRes or ""), "[^\r\n]+") do
        local line = tostring(rawLine)
        -- 过滤干扰行：表头 / EVENT / OK / 空行 / 不含逗号的行
        if line and #line > 0 and line:find(",", 1, true) then
            -- 以逗号全 split（SSID 若含逗号会把 tokens 拉到 >6 个，没关系，我们从末尾取）
            local tokens = {}
            for tk in string.gmatch(line, "([^,]*)") do
                table.insert(tokens, tk)
            end
            if #tokens >= 2 then
                local mac  = tostring(tokens[#tokens]     or ""):match("^%s*(.-)%s*$")
                local rssi = tostring(tokens[#tokens - 1] or ""):match("^%s*(.-)%s*$")

                -- ② 最后 1 列严格 MAC 校验（Ai-WB2-13 BSSID 冒号格式 6 字节）
                if mac:find(MAC_WIFI_REGEX) then
                    local rssiNum = tonumber(rssi)
                    -- ③ 倒数 2 列 RSSI 校验：必须是数字 + 合理范围（-100~-10 dBm，0/-1 乱码跳过）
                    if rssiNum and rssiNum <= -10 and rssiNum >= -100 then
                        totalScanned = totalScanned + 1
                        -- ④ 用户指定：仅前 MAX_REPORT_DEV=7 台进入上报数组与 reqWifi 字典
                        if #result < MAX_REPORT_DEV then
                            table.insert(result, mac .. "," .. tostring(math.floor(rssiNum)))
                            reqWifi[mac] = math.floor(rssiNum)
                        end
                    end
                end
            end
        end
    end

    -- ⑤ 截断日志：现场确认实际扫了多少、上报了多少（超 7 台就打印"截断提示"）
    if totalScanned > 0 then
        local reported = math.min(totalScanned, MAX_REPORT_DEV)
        if totalScanned > MAX_REPORT_DEV then
            log.info("wifi_bw20", string.format(
                "WiFi扫描 共%d台 → 仅上报前%d台(用户指定上限)，已截断%d台",
                totalScanned, MAX_REPORT_DEV, totalScanned - MAX_REPORT_DEV))
        else
            log.info("wifi_bw20", string.format(
                "WiFi扫描 共%d台 → 上报%d台（未达上限%d）",
                totalScanned, reported, MAX_REPORT_DEV))
        end
    end

    if #result > 0 then
        local result_str = table.concat(result, ",")
        if system_cfg.pushTime.scanTime > 0 then
            protocols.pushWifiScan(result_str)
            lastSendUtc = os.time()
        end

        if lbsPush then
            lbsPush = false
            -- 广播 WiFi 扫描结果给 lbs 模块（LBS 辅助定位预留）
            sys.publish("BW16_WLAN_SCAN_DONE", reqWifi)
        end
    end
end


-- =====================================================================
-- 【解析蓝牙扫描结果】→ 调用 protocols.pushBtScan → MQTT 上报 TYPE=05
--   Ai-WB2-13 实际 BLESCAN 返回（用户提供样例，每设备 3-4 行）：
--       Devices Found:1/36
--       name:N/A
--       MAC:3c137e358341        ← 12 hex，不带冒号！大小写混合都有
--       rssi:-88
--       ...
--       OK
--   解析策略：跨行正则  MAC:HEX...HEX\r\n...rssi:SIGNED_NUMBER
--     直接抽所有 MAC+rssi 对，跳过 name/Devices Found/OK 等干扰行
--   上报限制（用户指定）：
--     ★ 仅上报扫描结果的前 7 台设备（按返回顺序，不做 RSSI 排序）
-- =====================================================================
function parseBtData(scanRes)
    local results = {}
    local match_cnt      = 0   -- 正则 match 到的 MAC+rssi 总行数（含脏数据）
    local valid_total    = 0   -- 过滤后的真实有效设备数（日志用）
    local dirty_cnt      = 0   -- 被过滤掉的脏数据条数（日志用）
    local scanRes_str    = tostring(scanRes or "")

    -- ============================================================
    -- ★ 过滤1：先从第一行 Devices Found:X/Y 提取 Y=模块声称的真实设备总数
    --   （Ai-WB2-13 实测：Y之后的 9/Y ... 36/Y 全是 RAM 脏缓存，MAC=000000000000 rssi=0）
    --   如果匹配不到 Y（旧固件格式），fallback 到 9999（不做数量截断）
    -- ============================================================
    local claim_total = nil
    do
        local _, _, y = string.find(scanRes_str, "Devices Found:%s*%d+%s*/%s*(%d+)")
        if y then
            claim_total = tonumber(y)
        end
    end
    local dirty_by_idx    = 0   -- 因为 X>Y 被丢弃的条数
    local dirty_by_bad    = 0   -- 因为 MAC 全 0 / rssi 0 被丢弃的条数

    -- %s 可跨行吃 \r\n，因此无论 name 在哪一行、中间有多少空行都能匹配
    for mac, rssi in string.gmatch(scanRes_str, "MAC:(%x+)%s+rssi:([+-]?%d+)") do
        match_cnt = match_cnt + 1
        local keep = true

        -- ------------------------------------------------------------
        -- 过滤2：序号 > 模块声称的总数 Y → 必是脏缓存（Ai-WB2-13打印了没清的旧RAM内容）
        -- ------------------------------------------------------------
        if claim_total and match_cnt > claim_total then
            keep = false
            dirty_by_idx = dirty_by_idx + 1
        end

        -- ------------------------------------------------------------
        -- 过滤3：MAC 是 12 位全 0，或 rssi 是 0 → 垃圾无效数据
        --   （正常 BLE 广播 rssi 最小 -120、最大 -30，不可能等于 0；
        --     正常 MAC 也不会是 000000000000，那是 memset 0 后的默认值）
        -- ------------------------------------------------------------
        if keep then
            local rssi_num = tonumber(rssi) or 0
            if (mac == "000000000000") or (rssi_num == 0) then
                keep = false
                dirty_by_bad = dirty_by_bad + 1
            end
        end

        if keep then
            valid_total = valid_total + 1
            -- ★ 用户指定：仅前 MAX_REPORT_DEV=7 台进入上报数组
            if #results < MAX_REPORT_DEV then
                -- MAC 原样返回（不强制加冒号、不强制转大小写）→ 服务端指纹库一致比对
                table.insert(results, tostring(mac) .. "," .. tostring(rssi))
            end
        end
    end
    dirty_cnt = dirty_by_idx + dirty_by_bad

    -- ============================================================
    -- 截断日志：现场确认实际扫了多少、上报了多少（超 7 台就打印"截断提示"）
    --   · 用 valid_total（有效台数）打印，不再用 match_cnt（含脏数据的36台假数）
    --   · 如果有脏数据被过滤，额外打印【脏过滤】日志（现场一眼能看到模块又吐垃圾了）
    -- ============================================================
    if dirty_cnt > 0 then
        log.info("wifi_bw20", string.format(
            "蓝牙扫描【脏过滤】模块声称%d台 / 正则匹配到%d台 / 过滤掉脏数据%d台(序号>Y:%d, MAC0/rssi0:%d) → 真实有效%d台",
            claim_total or 0, match_cnt, dirty_cnt, dirty_by_idx, dirty_by_bad, valid_total))
    end
    if valid_total > 0 then
        local reported = math.min(valid_total, MAX_REPORT_DEV)
        if valid_total > MAX_REPORT_DEV then
            log.info("wifi_bw20", string.format(
                "蓝牙扫描 共%d台 → 仅上报前%d台(用户指定上限)，已截断%d台",
                valid_total, MAX_REPORT_DEV, valid_total - MAX_REPORT_DEV))
        else
            log.info("wifi_bw20", string.format(
                "蓝牙扫描 共%d台 → 上报%d台（未达上限%d）",
                valid_total, reported, MAX_REPORT_DEV))
        end
    end

    if #results > 0 then
        local result_str = table.concat(results, ",")
        if system_cfg.pushTime.scanTime > 0 then
            protocols.pushBtScan(result_str)
            lastSendUtc = os.time()
        end
    end
end


-- =====================================================================
-- UART 接收回调：区分 WiFi/BT 模式分别调用解析函数
-- =====================================================================
uart.on(uartid, "receive", function(id, len)
    local s = ""
    repeat
        s = uart.read(id, len)
        if #s > 0 then
            log.info("uart", "receive", id, #s, s)

            -- ============================================================
            -- 分支 1：开机 AT 探活期间 → 只匹配 "OK"，禁止走扫描解析器
            --   目的：避免 AT 回显 "AT\r\n" / "OK\r\n" 被 parseBtData/parseWifiData 解析干扰
            -- ============================================================
            if at_probe_in_progress then
                -- ★ 最简单：只要字符串里含 "OK" 这 2 个字符就算正常
                --   不用正则、不用边界、不用 3 层匹配，1 个 plain find 搞定
                if s and #s > 0 and string.find(s, "OK", 1, true) then
                    at_probe_got_ok = true
                    log.info("wifi_bw20", "[AT探活] 看到 OK 了（收到 " .. #s .. "B）→ 模块正常")
                end
                -- 探活期间的数据**绝对不进扫描解析器**，避免 AT/OK 回显被当成 MAC/rssi
            else
                -- ========================================================
                -- 分支 2：正常运行期间 → 按 scanMode 分发到对应解析函数
                -- ========================================================
                local mode = tostring((system_cfg and system_cfg.pushTime and system_cfg.pushTime.scanMode) or "BT_SCAN"):upper()
                if mode == "WIFI_SCAN" then
                    parseWifiData(s)
                else
                    -- BT/BLE 默认
                    parseBtData(s)
                end
            end
        end
        if #s == len then
            break
        end
    until s == ""
end)


-- =====================================================================
-- 事件订阅：wifiscan → 重新应用最新 scanMode/scanTime 重启扫描定时器
--   触发源（savePushTime 内部 publish）：
--     · AT+SCANTIMESET=xxx#  → 上报间隔变更
--     · AT+SCANMODESET=xxx#  → 扫描模式变更
-- =====================================================================
sys.subscribe("wifiscan", function(...)
    log.info("wifi_bw20", "收到 wifiscan 事件 → 按最新配置重启扫描定时器，参数:",
        tostring(select(1, ...) or "无（间隔/模式变更）"))
    restart_scan_timer()
end)


-- =====================================================================
-- 开机延迟初始化：等 system_cfg.pushTime 从 fskv 恢复完成
--   · system_cfg 的 taskInit sys.wait(3000) 才读 fskv → 这里等 4000ms 保险
--   · 避免一 require 就启动定时器导致：
--       1) scanTime 还没从 fskv 读出来，用默认 60s 错
--       2) scanMode 还没从 fskv 读出来，默认 BT_SCAN 错
--       3) 旧代码 require 瞬间就写 scanTime=0 → 给 sys.timerLoopStart 传 0ms 直接挂 VM
--   · 【用户指定新增】系统稳定后先做 AT 探活（发 AT，等 2s OK），正常/异常打日志，再启动扫描定时器
-- =====================================================================
sys.taskInit(function()
    sys.wait(4000)
    log.info("wifi_bw20", "开机延迟 4s → 系统已稳定，先做 AT 探活，再启动扫描定时器")

    -- ------------------------------------------------------------
    -- 步骤 1：清空 UART 接收缓冲（避免前 4 秒模块上电日志里混 "OK" 导致误判）
    --   LuatOS uart.read 不传长度会默认读全部？不对，官方 API 是 uart.read(id, len)，
    --   我们用 4096 循环读空，直到读不出数据为止
    -- ------------------------------------------------------------
    local clear_cnt = 0
    while true do
        local tmp = uart.read(uartid, 4096)
        if not tmp or #tmp == 0 then
            break
        end
        clear_cnt = clear_cnt + #tmp
        if clear_cnt > 16384 then break end   -- 防无限循环，缓冲最多清 16KB
    end
    if clear_cnt > 0 then
        log.info("wifi_bw20", string.format("[AT探活] 清空开机残留UART缓冲 %d 字节", clear_cnt))
    end

    -- ------------------------------------------------------------
    -- 步骤 2：重置结果 + 打开探活开关（UART 回调里只匹配 OK，不跑解析器）
    -- ------------------------------------------------------------
    at_probe_got_ok      = false
    at_probe_in_progress = true

    -- ------------------------------------------------------------
    -- 步骤 3：用户指定——探活命令换成 AT+BLEMODE=1\r\n（一举两得）
    --   · 同样会回 OK，能完成"模块是否正常"的探活判断
    --   · 顺便完成 Ai-WB2-13 开机蓝牙模式初始化（用户串口工具调试出来的规律，
    --     开机必须发一次 BLEMODE=1，之后所有 AT+BLESCAN 就都能出 Devices Found）
    --   · 所以之后每轮扫描前**不需要**再发 BLEMODE=1 了，也不用等 500ms
    -- ------------------------------------------------------------
    local at_cmd = "AT+BLEMODE=1\r\n"
    local write_bytes = uart.write(uartid, at_cmd)
    log.info("wifi_bw20", string.format("[AT探活] 发 %q → 写入%d字节",
        at_cmd:gsub("\r", "\\r"):gsub("\n", "\\n"), tonumber(write_bytes) or 0))

    -- ------------------------------------------------------------
    -- 步骤 4：最简单死等 2 秒（期间 UART 回调会把 at_probe_got_ok 置 true）
    --   不用 waitUntil、不用事件、不看返回值类型——完全避开各种固件差异坑
    -- ------------------------------------------------------------
    sys.wait(2000)

    -- ------------------------------------------------------------
    -- 步骤 5：关探活开关（必须！否则后续扫描数据永远不会被解析）
    -- ------------------------------------------------------------
    at_probe_in_progress = false

    -- ------------------------------------------------------------
    -- 步骤 6：根据结果打日志（严格按你指定文本）
    -- ------------------------------------------------------------
    if at_probe_got_ok then
        log.info("wifi_bw20", "====================================================================")
        log.info("wifi_bw20", "  ★★★ AT探活成功 —— Ai-WB2-13 模块运行正常 ★★★")
        log.info("wifi_bw20", "====================================================================")
    else
        log.error("wifi_bw20", "====================================================================")
        log.error("wifi_bw20", "  ★★★ AT探活失败（2秒超时未收到OK）—— Ai-WB2-13 模块异常 ★★★")
        log.error("wifi_bw20", "  排查顺序：① UART1 TX/RX 交叉接线是否正确  ② 波特率是否 115200")
        log.error("wifi_bw20", "            ③ 模块供电 / EN 脚是否已使能    ④ 模块固件是否正常")
        log.error("wifi_bw20", "====================================================================")
    end

    -- ------------------------------------------------------------
    -- 步骤 7：探活结束 → 再启动扫描定时器
    --   （无论探活成功/失败都启动，不能因为模块上电慢就永远不开扫描）
    -- ------------------------------------------------------------
    log.info("wifi_bw20", "AT探活结束 → 按 fskv 恢复的 scanMode/scanTime 启动扫描定时器")
    restart_scan_timer()
end)
