--[[
@module  main
@summary AIR780EGH 4G+GPS+MQTT测试（支持动态调整间隔，GPS仅定位成功时上报）
@version 2.5
@date    2026.05.11
@usage
1. 通过MQTT下发指令动态修改GPS/LBS/心跳数据上报周期
2. 命令格式：
   - AT+GPSTIMESET=<秒数>#    - GPS上报间隔（0~300秒，0=停止）
   - AT+LBSTIMESET=<秒数>#    - LBS上报间隔（0~300秒，0=停止）
   - AT+HEARTTIMESET=<秒数>#  - 心跳上报间隔（0~300秒，0=停止）
   - AT+STROBE=<LED>,<蜂鸣器># - 爆闪控制（1=开启，0=关闭，如AT+STROBE=1,1全开）
3. GPS未定位时不会发送GPS数据帧（LBS和心跳始终发送）
4. 电池电量通过ADC读取VBAT引脚，自动计算百分比
]]

-- ==================== 项目配置信息 ====================
PROJECT = "780EGH"           -- 项目名称
VERSION = "001.000.001"      -- 版本号（格式：主版本.次版本.修订号）

-- ==================== 模块导入 ====================
local sys = require("sys")        -- 系统任务调度模块
local exgnss = require("exgnss") -- GPS定位模块（扩展GNSS）
local lbsLoc2 = require("lbsLoc2")-- LBS基站定位模块

-- OTA远程升级模块（用于合宙IOT平台远程升级Lua脚本）
local libfota2 = require("libfota2")

-- 合宙IOT平台PRODUCT_KEY（用于OTA远程升级验证）
PRODUCT_KEY = "zzOLP8ZfNoUIKFquQI3KjVvBS6VNMesT"

-- ==================== GPIO29 初始化（最先执行） ====================
-- GPIO29为蜂鸣器升压开关：高电平=升压开启，低电平=升压关闭
-- 开机默认输出低电平（升压关闭，蜂鸣器不工作）
gpio.setup(29, 0)
log.info("GPIO29", "初始化完成，升压开关关闭")

-- ==================== LED控制配置 ====================
local LED_PIN = 1           -- LED控制引脚（PWM1）
local LED_FREQUENCY = 100   -- PWM频率（Hz）
local LED_DUTY_ON = 100     -- LED开启时的占空比（100%）
local led_state = false     -- LED当前状态（false=关闭，true=开启）

-- ==================== 爆闪/蜂鸣器配置 ====================
local BUZZER_PWM_CH = 4        -- 蜂鸣器PWM通道4
local BUZZER_FREQ = 4000       -- 蜂鸣器驱动频率
local BUZZER_DUTY = 50         -- 蜂鸣器占空比50%
local STROBE_ON_MS = 100       -- LED爆闪点亮时间（毫秒）
local STROBE_OFF_MS = 100      -- LED爆闪熄灭时间（毫秒）
local BUZZER_ON_MS = 100       -- 蜂鸣器响时间（毫秒）
local BUZZER_OFF_MS = 100      -- 蜂鸣器灭时间（毫秒）
local strobe_led_on = false    -- LED爆闪开关状态
local strobe_buzzer_on = false -- 蜂鸣器开关状态

-- ==================== 按键配置 ====================
local KEY_PIN = 22                  -- 按键引脚（GPIO22）
local LONG_PRESS_DURATION = 2000    -- 长按关机时间阈值（毫秒）
local key_ready = false             -- 按键是否就绪（开机延迟后变为true）

-- ==================== 网络状态变量 ====================
local net_connected = false  -- 网络连接状态
local local_ip = nil         -- 本地IP地址

-- ==================== GPS定位状态变量 ====================
local gps_fixed = false      -- GPS是否已定位
local gps_lat = nil          -- 纬度（度分格式）
local gps_lng = nil          -- 经度（度分格式）
local gps_alt = nil          -- 海拔高度（米）
local gps_speed = nil        -- 速度（km/h）
local gps_course = nil       -- 航向（度）
local gps_satellites = nil   -- 卫星数量

-- ==================== LBS基站定位状态变量 ====================
local lbs_lat = nil   -- LBS纬度（十进制度）
local lbs_lng = nil   -- LBS经度（十进制度）
local lbs_time = nil  -- LBS定位时间

-- ==================== 电池电量状态 ====================
local battery_level = 80     -- 当前电池电量百分比（默认80%）
local battery_voltage = 0    -- 当前电池电压（V）

-- ==================== 上报间隔配置（单位：秒） ====================
local gps_report_interval = 60      -- GPS上报间隔（默认60秒）
local lbs_report_interval = 60       -- LBS上报间隔（默认40秒）
local heartbeat_interval = 60        -- 心跳上报间隔（默认60秒）

-- ==================== 上报协议配置 ====================
local PROTOCOL_START = "@UAV01"           -- 协议起始标识
local FRAME_TYPE_GPS = "02"               -- GPS数据帧类型
local FRAME_TYPE_LBS = "07"               -- LBS数据帧类型
local FRAME_TYPE_HEARTBEAT = "01"         -- 心跳数据帧类型

-- ==================== AES加密配置 ====================
-- 与安全帽项目一致：AES-128-CBC + PKCS7 padding
local AES_KEY = "3684364135434515"
local AES_IV  = "6841578526328638"

-- ==================== MQTT客户端相关变量（必须在 encrypt_and_publish 之前声明） ====================
-- Lua local 变量从上到下依次绑定，encrypt_and_publish 闭包捕获这些变量，
-- 如果它们在函数之后声明，闭包引用的就是全局变量（永远是 nil）
local mqttc = nil
local mqtt_status = false
local g_msg_count = 0
local pub_topic = "UavLocation"
local sub_topic = ""

-- AES加密并发布消息（统一入口，所有上报帧都走这里）
--   流程：明文 → AES-128-CBC加密 → Base64编码 → 直接调 mqttc:publish
--   为什么不用 sys.publish：LuatOS 事件层多参数传递不稳定（二进制含\0会截断），
--   之前三次 VM crash 都是 sys.publish 导致。直接调 mqttc:publish 最稳。
--   为什么要 Base64：MQTT publish 虽支持 binary，但 Base64 是纯 ASCII，服务器端处理更方便
-- @param plaintext: 明文协议帧（如 "@UAV01,IMEI,02,...,CRC*"）
local function encrypt_and_publish(plaintext)
    local ok, encrypted = pcall(crypto.cipher_encrypt, "AES-128-CBC", "PKCS7", plaintext, AES_KEY, AES_IV)
    if ok and encrypted then
        local b64 = crypto.base64_encode(encrypted)
        if b64 then
            log.debug("AES", "enc", #plaintext, "->", #encrypted, "->", #b64)
            -- 直接调用 mqttc:publish，不走任何事件/队列
            -- 之前 sys.publish 崩是因为事件层参数传递不稳定
            if mqttc and mqtt_status then
                local recQos = mqttc:publish(pub_topic, b64, 1)
                if recQos then
                    g_msg_count = g_msg_count + 1
                else
                    log.warn("MQTT", "publish 返回 nil")
                end
            else
                log.warn("MQTT", "未连接，丢弃本次上报")
            end
        else
            log.error("AES", "Base64编码失败")
        end
    else
        log.error("AES", "加密失败，跳过本次上报", tostring(encrypted))
    end
end

-- ==================== fskv配置持久化模块 ====================
-- fskv是LuatOS系统预加载的全局模块，无需require，直接使用即可
-- 用于将配置（如上报间隔）保存到Flash，断电重启后自动恢复
local fskv_ready = false                  -- fskv模块是否初始化成功

-- 存储键名常量（用于Flash存储的键值对）
local KV_GPS_INTERVAL = "gps_int"         -- GPS上报间隔存储键
local KV_LBS_INTERVAL = "lbs_int"         -- LBS上报间隔存储键
local KV_HEART_INTERVAL = "heart_int"     -- 心跳上报间隔存储键

-- 初始化fskv模块
local function init_fskv()
    if fskv_ready then return true end    -- 已初始化则直接返回
    if not fskv then
        log.warn("fskv", "模块不可用")
        return false
    end
    -- 使用pcall捕获初始化异常，避免崩溃
    local ok, err = pcall(fskv.init)
    if ok then
        fskv_ready = true
        log.info("fskv", "初始化成功")
        return true
    else
        log.warn("fskv", "初始化失败:", err)
        return false
    end
end

-- 保存配置到fskv（Flash存储）
-- @param key: 存储键名
-- @param value: 存储值
local function save_config(key, value)
    if not fskv_ready then return false end
    local ok, err = pcall(fskv.set, key, value)
    if ok then
        log.info("fskv", "保存成功", key, value)
        return true
    else
        log.warn("fskv", "保存失败", key, err)
        return false
    end
end

-- 从fskv读取配置（Flash存储）
-- @param key: 存储键名
-- @return: 读取的值（数字类型），失败返回nil
local function load_config(key)
    if not fskv_ready then return nil end
    local ok, value = pcall(fskv.get, key)
    if ok and value ~= nil then
        return tonumber(value)
    end
    return nil
end

-- ==================== 经纬度转换函数 ====================
-- 将度分格式（dddmm.mmmm）转换为十进制度格式（带7位小数）
-- @param deg: 度分格式数值（如 3018.5654 = 30度18.5654分）
-- @param is_lng: 是否为经度（未使用，预留参数）
-- @return: 十进制度格式字符串（如 "30.1856547"）
local function deg_to_dd(deg, is_lng)
    if not deg or deg == 0 then
        return "0.0000000"
    end
    local abs_deg = math.abs(deg)
    local dd
    -- 判断是否为度分格式（数值大于1000表示度分格式）
    if abs_deg > 1000 then
        -- 度分格式转换：dddmm.mmmm -> ddd + mm.mmmm/60
        local d = math.floor(abs_deg / 100)    -- 提取度
        local m = abs_deg - d * 100            -- 提取分
        dd = d + m / 60                        -- 转换为十进制度
    else
        -- 已经是十进制度格式，直接使用
        dd = abs_deg
    end
    return string.format("%.7f", dd)           -- 保留7位小数
end

-- ==================== CRC32校验计算 ====================
-- 计算数据的CRC32校验值，用于数据帧完整性验证
-- @param data: 待计算的数据字符串
-- @return: CRC32校验值（8位十六进制字符串）
local function calculate_crc32(data)
    local crc = crypto.crc32(data)
    return string.format("%08x", crc)
end

-- ==================== 电池电量读取模块 ====================
local voltageHistory = {}    -- 电压历史表（用于滑动平均滤波）

-- 读取电池电量（通过ADC读取VBAT引脚）
-- Air780EGH使用adc.CH_VBAT通道读取电池电压
local function read_battery()
    local batV = 0
    -- 打开ADC通道读取电压
    if adc.open(adc.CH_VBAT) then
        local v = adc.get(adc.CH_VBAT)
        
        -- 滑动平均滤波（最近10次采样）
        table.insert(voltageHistory, v)
        if #voltageHistory > 10 then
            table.remove(voltageHistory, 1)
        end
        
        -- 计算平均值
        local sum = 0
        for _, val in ipairs(voltageHistory) do
            sum = sum + val
        end
        local filteredV = math.floor(sum / #voltageHistory)
        
        -- 转换为电压值（mV -> V）
        battery_voltage = filteredV / 1000
        
        -- 根据电压计算电量百分比（锂电池特性）
        -- 3300mV = 0%，4200mV = 100%
        if filteredV >= 4200 then
            batV = 100
        elseif filteredV <= 3300 then
            batV = 0
        else
            batV = math.floor((filteredV - 3300) * 100 / (4200 - 3300))
        end
        
        adc.close(adc.CH_VBAT)
        battery_level = batV
        log.info("BATTERY", "原始电压", v, "mV", "滤波后", filteredV, "mV", "电量", batV .. "%")
    else
        log.warn("BATTERY", "读取失败")
    end
end

-- ==================== MQTT配置 ====================
local mqtt_host = "116.62.161.117"    -- MQTT服务器地址
local mqtt_port = 1883                 -- MQTT服务器端口
local mqtt_isssl = false               -- 是否使用SSL加密
local client_id = "abc"                -- 客户端ID（将使用IMEI替代）
local user_name = "9linked"            -- MQTT用户名
local password = "9linked!@Ksp"        -- MQTT密码

-- ==================== 网络事件处理 ====================
-- 网络连接成功回调
local function ip_ready_func(ip, adapter)
    if adapter == socket.LWIP_GP then
        net_connected = true
        local_ip = ip
        log.info("网络连接成功", "IP_READY", ip)
    end
end

-- 网络断开回调
local function ip_lose_func(adapter)
    if adapter == socket.LWIP_GP then
        net_connected = false
        local_ip = nil
        log.warn("网络连接断开", "IP_LOSE")
    end
end

-- 订阅网络事件
sys.subscribe("IP_READY", ip_ready_func)
sys.subscribe("IP_LOSE", ip_lose_func)

-- ==================== GPS状态处理 ====================
-- GPS状态变化回调
-- @param event: 事件类型（"FIXED"=定位成功，"LOSE"=定位丢失）
-- @param ticks: 时间戳
local function gnss_state(event, ticks)
    log.info("GPS", "状态变化", event)
    if event == "FIXED" then
        gps_fixed = true
        -- 读取RMC数据（推荐最小定位信息）
        local rmc = exgnss.rmc(0)
        if rmc then
            gps_lat = rmc.lat      -- 纬度
            gps_lng = rmc.lng      -- 经度
            gps_speed = rmc.speed  -- 速度
            gps_course = rmc.course-- 航向
        end
        -- 读取GGA数据（包含海拔和卫星数）
        local gga = exgnss.gga(0)
        if gga then
            gps_alt = gga.alt          -- 海拔
            gps_satellites = gga.sats  -- 卫星数
        end
    elseif event == "LOSE" then
        gps_fixed = false
        log.warn("GPS定位丢失")
    end
end

-- 订阅GPS状态事件
sys.subscribe("GNSS_STATE", gnss_state)

-- ==================== 系统初始化任务 ====================
-- 负责加载保存的配置参数
sys.taskInit(function()
    sys.wait(100)  -- 等待系统稳定

    -- 初始化看门狗（超时时间10秒，超过10秒未喂狗则自动重启）
    if wdt then
        wdt.init(10000)  -- 设置看门狗超时时间为10000ms（10秒）
        log.info("WDT", "看门狗初始化成功，超时时间: 10秒")
    else
        log.warn("WDT", "看门狗模块不可用")
    end
    
    -- 初始化fskv并加载保存的配置
    init_fskv()
    
    -- 加载GPS上报间隔配置
    local saved_gps = load_config(KV_GPS_INTERVAL)
    if saved_gps ~= nil and saved_gps >= 0 and saved_gps <= 300 then
        gps_report_interval = saved_gps
        log.info("Config", "恢复GPS间隔:", gps_report_interval)
    end
    
    -- 加载LBS上报间隔配置
    local saved_lbs = load_config(KV_LBS_INTERVAL)
    if saved_lbs ~= nil and saved_lbs >= 0 and saved_lbs <= 300 then
        lbs_report_interval = saved_lbs
        log.info("Config", "恢复LBS间隔:", lbs_report_interval)
    end
    
    -- 加载心跳上报间隔配置
    local saved_heart = load_config(KV_HEART_INTERVAL)
    if saved_heart ~= nil and saved_heart >= 0 and saved_heart <= 300 then
        heartbeat_interval = saved_heart
        log.info("Config", "恢复心跳间隔:", heartbeat_interval)
    end
    
    log.info("Config", "配置初始化完成", "GPS:", gps_report_interval, "LBS:", lbs_report_interval, "Heart:", heartbeat_interval)
end)

-- ==================== 看门狗喂狗任务 ====================
-- 每隔5秒喂一次狗（必须小于看门狗超时时间10秒）
sys.taskInit(function()
    while true do
        if wdt then
            wdt.feed()  -- 喂狗（重置看门狗计数器）
             log.debug("WDT", "喂狗成功")
        end
        sys.wait(5000)  -- 每5秒喂一次狗
    end
end)

-- ==================== LED+按键初始化任务 ====================
sys.taskInit(function()
    sys.wait(100)
    
    -- 初始化LED为关闭状态（占空比0）
    pwm.open(LED_PIN, LED_FREQUENCY, 0)
    led_state = false
    
    -- 配置按键消抖（如果支持）
    if gpio.debounce then
        gpio.debounce(KEY_PIN, 10)
    end
    
    -- 短按有效标志（用于区分短按和长按）
    local short_press_valid = false
    
    -- 配置按键中断回调
    gpio.setup(KEY_PIN, function()
        local level = gpio.get(KEY_PIN)
        
        if level == 0 then
            -- 按键按下
            short_press_valid = true  -- 设置短按有效标志
            
            -- 启动短按超时任务（500ms后短按失效）
            sys.taskInit(function()
                sys.wait(500)
                short_press_valid = false  -- 超过500ms后短按无效
            end)
            
            -- 启动长按检测任务（检测关机）
            sys.taskInit(function()
                local press_time = 0
                -- 循环检测按键是否持续按下
                while gpio.get(KEY_PIN) == 0 and press_time < LONG_PRESS_DURATION do
                    sys.wait(100)
                    press_time = press_time + 100
                end
                -- 如果按键仍按下且达到长按时间，触发关机
                if gpio.get(KEY_PIN) == 0 and press_time >= LONG_PRESS_DURATION then
                    log.info("KEY", "长按关机触发")
                    -- 关机前GPIO25快闪三次
                    for i = 1, 3 do
                        gpio.set(25, 1)
                        sys.wait(100)
                        gpio.set(25, 0)
                        sys.wait(100)
                    end
                    log.info("KEY", "执行关机...")
                    pm.shutdown()
                end
            end)
        else
            -- 按键释放
            if key_ready then
                if short_press_valid then
                    -- 短按有效，控制LED开关
                    led_state = not led_state
                    if led_state then
                        pwm.close(LED_PIN)
                        pwm.open(LED_PIN, LED_FREQUENCY, LED_DUTY_ON)
                    else
                        pwm.close(LED_PIN)
                        pwm.open(LED_PIN, LED_FREQUENCY, 0)
                    end
                    log.info("KEY", "短按控制LED，状态:", led_state)
                else
                    log.info("KEY", "按下时间超过0.5秒，不控制LED")
                end
            else
                log.info("KEY", "按键尚未就绪，请等待开机延迟")
            end
        end
    end, gpio.PULLUP)  -- 上拉输入模式
    
    log.info("LED/KEY初始化完成")
    
    -- 开机延迟1秒后按键就绪（防止误触发）
    sys.wait(1000)
    key_ready = true
    log.info("KEY", "按键就绪，可以控制LED")
end)



-- ==================== GPIO25 LED控制任务（开机指示灯） ====================
sys.taskInit(function()
    -- 设置GPIO25为输出模式，初始高电平（关闭LED）
    gpio.setup(25, 1, gpio.PULLUP)
    log.info("LED", "GPIO25初始化完成")

    -- 开机后快闪两次（指示开机完成）
    log.info("LED", "开机快闪两次")
    for i = 1, 2 do
        gpio.set(25, 0)  -- 低电平点亮LED
        sys.wait(100)
        gpio.set(25, 1)  -- 高电平熄灭LED
        sys.wait(100)
    end

    -- 4G网络状态指示循环
    log.info("LED", "进入4G网络指示模式")
    while true do
        if net_connected then
            -- 网络已连接：每5秒闪烁一次
            log.info("网络已连接，闪烁LED")
            gpio.set(25, 0)  -- 低电平点亮LED
            sys.wait(100)
            gpio.set(25, 1)  -- 高电平熄灭LED
            sys.wait(4900)  -- 总共5秒（减去闪烁的100ms）
        else
            -- 网络未连接：LED不亮（保持高电平）
            log.info("网络未连接")
            sys.wait(1000)  -- 每秒检查一次网络状态
        end
    end
end)

-- ==================== GPIO20 GPS指示灯任务 ====================
sys.taskInit(function()
    -- 设置GPIO20为输出模式，初始高电平（关闭LED）
    gpio.setup(20, 1, gpio.PULLUP)
    log.info("LED", "GPIO20初始化完成，GPS指示灯")

    -- 开机后等待3秒再开始GPS指示
    log.info("LED", "GPS指示灯等待3秒后开始工作")
    sys.wait(3000)

    -- GPS状态指示循环
    while true do
        if gps_fixed then
            -- GPS已定位：每5秒闪烁一次
            log.info("GPS已定位，闪烁LED")
            gpio.set(20, 0)  -- 低电平点亮LED
            sys.wait(100)
            gpio.set(20, 1)  -- 高电平熄灭LED
            sys.wait(4900)  -- 总共5秒（减去闪烁的100ms）
        else
            -- GPS未定位：每3秒快闪三次
            for i = 1, 3 do
                gpio.set(20, 0)  -- 低电平点亮LED
                sys.wait(100)
                gpio.set(20, 1)  -- 高电平熄灭LED
                sys.wait(100)
            end
            log.info("GPS未定位，快闪LED")
            sys.wait(2600)  -- 总共3秒（减去闪烁时间约400ms）
        end
    end
end)

-- ==================== 爆闪/蜂鸣器控制 ====================
-- 蜂鸣器开关只切升压与状态标志，快速响灭节奏由独立任务执行
local function set_buzzer(on)
    if on then
        gpio.set(29, 1)  -- 打开升压
        strobe_buzzer_on = true
        log.info("STROBE", "蜂鸣器开启（快速响灭）")
    else
        strobe_buzzer_on = false
        pwm.close(BUZZER_PWM_CH)  -- 停止PWM输出
        gpio.set(29, 0)  -- 关闭升压
        log.info("STROBE", "蜂鸣器关闭")
    end
end

-- 蜂鸣器快速响灭任务：strobe_buzzer_on为true时 响100ms/灭100ms 循环
sys.taskInit(function()
    sys.wait(100)
    while true do
        if strobe_buzzer_on then
            pwm.open(BUZZER_PWM_CH, BUZZER_FREQ, BUZZER_DUTY)
            sys.wait(BUZZER_ON_MS)
            pwm.close(BUZZER_PWM_CH)
            sys.wait(BUZZER_OFF_MS)
        else
            sys.wait(200)
        end
    end
end)

-- LED爆闪任务：strobe_led_on为true时快速闪烁
sys.taskInit(function()
    sys.wait(100)
    while true do
        if strobe_led_on then
            pwm.open(LED_PIN, LED_FREQUENCY, LED_DUTY_ON)
            sys.wait(STROBE_ON_MS)
            pwm.open(LED_PIN, LED_FREQUENCY, 0)
            sys.wait(STROBE_OFF_MS)
        else
            sys.wait(200)
        end
    end
end)

-- ==================== LBS基站定位采集任务 ====================
sys.taskInit(function()
    -- 等待网络就绪
    while not socket.adapter(socket.dft()) do
        sys.waitUntil("IP_READY", 1000)
    end
    log.info("LBS", "网络就绪，开始基站定位采集")
    
    -- 循环采集基站定位
    while true do
        -- 请求基站信息（超时15秒）
        mobile.reqCellInfo(15)
        
        -- 等待基站信息更新（超时3秒）
        sys.waitUntil("CELL_INFO_UPDATE", 3000)
        
        -- 请求LBS定位（超时5秒）
        local lat, lng, t = lbsLoc2.request(5000)
        
        if lat and lng then
            lbs_lat = lat
            lbs_lng = lng
            lbs_time = t
            log.info("LBS定位成功", string.format("%.6f", lat), string.format("%.6f", lng))
        else
            log.warn("LBS定位失败")
            lbs_lat = nil
            lbs_lng = nil
        end
        
        -- 每分钟采集一次
        sys.wait(60000)
    end
end)

-- ==================== MQTT连接函数 ====================
function mqttConnect()
    -- 如果已有连接，先断开
    if mqttc ~= nil and mqtt_status then
        mqttc:close()
        sys.wait(1000)
    end
    
    -- 使用IMEI作为客户端ID（唯一标识）
    client_id = mobile.imei() or "air780egh_test"
    sub_topic = client_id  -- 订阅以IMEI命名的主题（接收下行指令）
    log.info("mqtt", "pub topic", pub_topic, "sub topic", sub_topic)
    
    -- 创建MQTT客户端
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl)
    if not mqttc then
        log.error("MQTT", "创建客户端失败")
        return
    end
    
    -- 设置认证信息
    mqttc:auth(client_id, user_name, password)
    
    -- 启用自动重连（断线后3秒重连）
    mqttc:autoreconn(true, 3000)
    
    -- 设置事件回调
    mqttc:on(function(mqtt_client, event, data, payload)
        log.info("mqtt", "event", event, data or "", payload or "")
        
        if event == "conack" then
            -- 连接成功
            mqtt_status = true
            mqtt_client:subscribe(sub_topic)  -- 订阅下行主题
            log.info("MQTT", "连接成功，已订阅: " .. sub_topic)
            sys.publish("mqtt_conack")  -- 发布连接成功事件
        elseif event == "suback" then
            -- 订阅成功
            log.info("MQTT", "订阅成功")
        elseif event == "recv" then
            -- 收到下行消息（远程指令）
            log.info("mqtt", "downlink", "topic", data, "payload_len", #payload)
            
            if payload and type(payload) == "string" and #payload > 0 then
                -- 下行解密流程：Base64 解码 → AES-128-CBC 解密（与上行对称）
                --   服务器格式：明文AT指令 → AES加密 → Base64编码 → MQTT发送
                --   设备格式：MQTT收到 → Base64解码 → AES解密 → 明文AT指令
                local downdata = ""
                -- 尝试1：直接对原始 payload 做 AES 解密（服务器发的是二进制密文）
                if (#payload % 16) == 0 then
                    local ok, decrypted = pcall(crypto.cipher_decrypt, "AES-128-CBC", "PKCS7", payload, AES_KEY, AES_IV)
                    if ok and decrypted and #decrypted > 0 then
                        downdata = decrypted
                        log.info("AES", "下行解密成功(直接二进制)，明文长度", #downdata)
                    end
                end
                -- 尝试2：Base64 解码后 AES 解密（服务器发的是 Base64 字符串）
                if #downdata == 0 then
                    local b64_ok, binary = pcall(crypto.base64_decode, payload)
                    if b64_ok and binary and #binary > 0 and (#binary % 16) == 0 then
                        local ok, decrypted = pcall(crypto.cipher_decrypt, "AES-128-CBC", "PKCS7", binary, AES_KEY, AES_IV)
                        if ok and decrypted and #decrypted > 0 then
                            downdata = decrypted
                            log.info("AES", "下行解密成功(Base64解码后)，明文长度", #downdata)
                        end
                    end
                end
                if #downdata == 0 then
                    log.warn("AES", "下行解密失败，丢弃该包（长度", #payload, "字节）")
                    return
                end
                
                -- 解析GPS上报间隔指令：AT+GPSTIMESET=<秒数>
                local gps_cmd = downdata:match("AT%+GPSTIMESET=(%d+)")
                if gps_cmd then
                    local interval = tonumber(gps_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        gps_report_interval = interval
                        save_config(KV_GPS_INTERVAL, interval)  -- 保存到Flash
                        log.info("MQTT", "设置GPS上报间隔", gps_report_interval, "秒")
                    else
                        log.warn("MQTT", "无效的GPS间隔", interval)
                    end
                end
                
                -- 解析LBS上报间隔指令：AT+LBSTIMESET=<秒数>
                local lbs_cmd = downdata:match("AT%+LBSTIMESET=(%d+)")
                if lbs_cmd then
                    local interval = tonumber(lbs_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        lbs_report_interval = interval
                        save_config(KV_LBS_INTERVAL, interval)  -- 保存到Flash
                        log.info("MQTT", "设置LBS上报间隔", lbs_report_interval, "秒")
                    else
                        log.warn("MQTT", "无效的LBS间隔", interval)
                    end
                end
                
                -- 解析心跳上报间隔指令：AT+HEARTTIMESET=<秒数>
                local heart_cmd = downdata:match("AT%+HEARTTIMESET=(%d+)")
                if heart_cmd then
                    local interval = tonumber(heart_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        heartbeat_interval = interval
                        save_config(KV_HEART_INTERVAL, interval)  -- 保存到Flash
                        log.info("MQTT", "设置心跳上报间隔", heartbeat_interval, "秒")
                    else
                        log.warn("MQTT", "无效的心跳间隔", interval)
                    end
                end

                -- 解析爆闪控制指令：AT+STROBE=<LED>,<蜂鸣器>
                -- 参数1控制LED爆闪，参数2控制蜂鸣器（1=开，0=关）
                local strobe_led, strobe_buzzer = downdata:match("AT%+STROBE=(%d+),(%d+)")
                if strobe_led then
                    local led_flag = tonumber(strobe_led)
                    local buzzer_flag = tonumber(strobe_buzzer)

                    -- LED爆闪控制
                    strobe_led_on = (led_flag == 1)
                    if not strobe_led_on then
                        -- 关闭爆闪时确保LED熄灭
                        pwm.open(LED_PIN, LED_FREQUENCY, 0)
                        led_state = false
                    end

                    -- 蜂鸣器控制（GPIO29升压 + PWM4驱动）
                    set_buzzer(buzzer_flag == 1)

                    log.info("MQTT", "爆闪指令", "LED:", led_flag, "蜂鸣器:", buzzer_flag)
                end
            end
        elseif event == "sent" then
            -- 消息发送成功
            log.info("MQTT", "消息发送成功")
        elseif event == "disconnect" then
            -- 连接断开
            mqtt_status = false
            log.warn("MQTT", "连接断开")
        end
    end)
    
    -- 发起连接
    mqttc:connect()
    
    -- 等待连接确认（超时30秒）
    sys.waitUntil("mqtt_conack", 30000)
    
    -- 保持连接直到断开（autoreconn=true 时断了会自动重连）
    -- encrypt_and_publish 直接调 mqttc:publish，不需要消息循环
    while mqtt_status do
        sys.wait(1000)
    end
    
    -- 清理连接
    mqtt_status = false
    if mqttc then
        mqttc:close()
        mqttc = nil
    end
end

-- ==================== MQTT连接管理任务 ====================
sys.taskInit(function()
    sys.waitUntil("IP_READY")  -- 等待网络就绪
    sys.wait(2000)             -- 等待2秒稳定
    
    -- 循环连接MQTT（断开后自动重连）
    while true do
        mqttConnect()
        log.info("MQTT", "连接断开，3秒后重连...")
        sys.wait(3000)
    end
end)

-- ==================== GPS数据上报任务 ====================
-- 特点：仅当GPS已定位时才发送GPS数据帧
sys.taskInit(function()
    while true do
        local interval = gps_report_interval
        
        -- 检查上报间隔是否有效（0=停止上报）
        if interval > 0 then
            -- 限制间隔范围（1~300秒）
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end
            
            -- 等待上报间隔
            sys.wait(interval * 1000)
            
            -- 检查MQTT连接状态
            if mqtt_status then
                -- 仅当GPS已定位时才发送数据
                if gps_fixed then
                    -- 每次上报前重新读取最新GPS数据
                    local rmc = exgnss.rmc(0)
                    if rmc then
                        gps_lat = rmc.lat
                        gps_lng = rmc.lng
                        gps_speed = rmc.speed
                        gps_course = rmc.course
                    end
                    local gga = exgnss.gga(0)
                    if gga then
                        gps_alt = gga.alt
                        gps_satellites = gga.sats
                    end
                    
                    local imei = mobile.imei() or "000000000000000"
                    
                    -- 转换经纬度格式（度分 -> 十进制，7位小数）
                    local lat_str = deg_to_dd(gps_lat, false)
                    local lat_hemisphere = (gps_lat or 0) >= 0 and "N" or "S"
                    local lng_str = deg_to_dd(gps_lng, true)
                    local lng_hemisphere = (gps_lng or 0) >= 0 and "E" or "W"
                    
                    -- 速度转换（km/h -> knots）
                    local gps_speed_knots = (gps_speed or 0) * 1.94384
                    local speed_str = string.format("%.1f", math.min(math.max(gps_speed_knots, 0), 999.9))
                    local course_str = string.format("%.1f", math.min(math.max(gps_course or 0, 0), 359.9))
                    
                    -- 组装数据部分
                    local data_part = string.format("%s,%s,%s,%s,%s,%s",
                        lat_str, lat_hemisphere, lng_str, lng_hemisphere, speed_str, course_str)
                    
                    -- 计算CRC32校验
                    local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_GPS, data_part)
                    local crc = calculate_crc32(crc_data)
                    
                    -- 组装完整消息帧
                    local gps_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_GPS, data_part, crc)
                    
                    -- AES加密后发布
                    encrypt_and_publish(gps_msg)
                    log.info("MQTT", "发送GPS数据", "间隔", interval, "秒", "经纬度", lat_str, lng_str)
                else
                    log.info("MQTT", "GPS未定位，本次不上报")
                end
            else
                log.info("MQTT", "未连接，跳过GPS上报")
            end
        else
            -- 上报间隔为0，等待1秒后重新检查
            sys.wait(1000)
        end
    end
end)

-- ==================== LBS数据上报任务 ====================
sys.taskInit(function()
    while true do
        local interval = lbs_report_interval
        
        -- 检查上报间隔是否有效
        if interval > 0 then
            -- 限制间隔范围
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end
            
            -- 等待上报间隔
            sys.wait(interval * 1000)
            
            -- 检查MQTT连接状态
            if mqtt_status then
                local imei = mobile.imei() or "000000000000000"
                
                -- 格式化经纬度（7位小数）
                local lbs_lat_str = string.format("%.7f", lbs_lat or 0)
                local lbs_lng_str = string.format("%.7f", lbs_lng or 0)
                
                -- 组装数据部分
                local data_part = string.format("%s,%s", lbs_lat_str, lbs_lng_str)
                
                -- 计算CRC32校验
                local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_LBS, data_part)
                local crc = calculate_crc32(crc_data)
                
                -- 组装完整消息帧
                local lbs_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_LBS, data_part, crc)
                
                -- AES加密后发布
                encrypt_and_publish(lbs_msg)
                log.info("MQTT", "发送LBS数据", "间隔", interval, "秒")
            else
                log.info("MQTT", "未连接，跳过LBS上报")
            end
        else
            sys.wait(1000)
        end
    end
end)

-- ==================== 状态打印任务 ====================
-- 每3秒打印一次系统状态，便于调试
sys.taskInit(function()
    sys.wait(3000)  -- 延迟3秒启动
    log.info("========== 4G+GPS+MQTT测试开始（GPS仅定位成功上报） ==========")
    
    while true do
        local ip, netmask, gateway = socket.localIP(socket.LWIP_GP)
        
        -- 打印4G网络状态
        log.info("---------- 4G网络状态 ----------")
        log.info("网络连接", net_connected and "已连接" or "未连接", "IP", ip or "无")
        log.info("IMEI", mobile.imei() or "无", "ICCID", mobile.iccid() or "无")
        log.info("CSQ", mobile.csq() or 0, "RSRP", mobile.rsrp() or 0, "dBm")
        
        -- 打印GPS状态
        log.info("---------- GPS状态 ----------")
        log.info("定位", gps_fixed and "已定位" or "未定位")
        log.info("经纬度", gps_lat and string.format("%.6f", gps_lat) or "无", gps_lng and string.format("%.6f", gps_lng) or "无")
        log.info("速度", gps_speed and string.format("%.2f", gps_speed) or "无", "km/h")
        log.info("卫星数", gps_satellites or 0)
        
        -- 打印LBS状态
        log.info("---------- LBS最新定位 ----------")
        log.info("基站定位", lbs_lat and string.format("%.6f", lbs_lat) or "无", lbs_lng and string.format("%.6f", lbs_lng) or "无")
        
        -- 打印上报配置
        log.info("---------- 上报配置 ----------")
        log.info("GPS上报间隔", gps_report_interval, "秒", (gps_report_interval == 0 and "【已停止】" or ""))
        log.info("LBS上报间隔", lbs_report_interval, "秒", (lbs_report_interval == 0 and "【已停止】" or ""))
        log.info("心跳上报间隔", heartbeat_interval, "秒", (heartbeat_interval == 0 and "【已停止】" or ""))
        log.info("MQTT状态", mqtt_status and "已连接" or "未连接", "已发消息数", g_msg_count)
        
        log.info("--------------------------------")
        
        -- 每3秒打印一次
        sys.wait(3000)
    end
end)

-- ==================== GPS模块初始化任务 ====================
sys.taskInit(function()
    -- 等待网络连接
    while not net_connected do
        sys.wait(1000)
    end
    
    log.info("========== GPS初始化开始 ==========")
    
    -- GNSS配置参数
    local gnssotps = { 
        gnssmode = 1,      -- 定位模式：1=GPS+北斗混合定位
        agps_enable = true, -- 启用AGPS辅助定位（加快首次定位）
        debug = false       -- 关闭调试日志
    }
    
    -- 配置GNSS模块
    exgnss.setup(gnssotps)
    
    -- 打开GNSS模块（使用默认UART端口，标签为"helmet_gps"）
    exgnss.open(exgnss.DEFAULT, {tag = "helmet_gps"})
    
    log.info("GPS已启动，等待定位...")
end)

-- ==================== 心跳数据上报任务 ====================
sys.taskInit(function()
    -- 等待网络就绪
    while not socket.adapter(socket.dft()) do
        sys.wait(1000)
    end
    
    log.info("========== 心跳任务启动 ==========")
    
    while true do
        local interval = heartbeat_interval
        
        -- 心跳间隔为0时，停止上报
        if interval <= 0 then
            sys.wait(5000)
            log.info("MQTT", "心跳上报已停止")
        else
            -- 限制间隔范围
            if interval > 300 then interval = 300 end
            
            -- 等待上报间隔
            sys.wait(interval * 1000)
            
            -- 检查MQTT连接状态
            if mqtt_status then
                -- 读取电池电量
                read_battery()
                
                local imei = mobile.imei() or "000000000000000"
                local battery = battery_level
                local csq = mobile.csq() or 0
                local iccid = mobile.iccid() or "00000000000000000000"
                local gps_flag = gps_fixed and "A" or "V"  -- A=定位有效，V=定位无效
                
                -- 组装数据部分
                local data_part = string.format("%d,%d,%s,%s", battery, csq, iccid, gps_flag)
                
                -- 计算CRC32校验
                local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_HEARTBEAT, data_part)
                local crc = calculate_crc32(crc_data)
                
                -- 组装完整消息帧
                local heartbeat_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_HEARTBEAT, data_part, crc)
                
                -- AES加密后发布
                encrypt_and_publish(heartbeat_msg)
                log.info("MQTT", "发送心跳数据", "电量", battery, "信号", csq, "GPS", gps_flag)
            else
                log.info("MQTT", "未连接，跳过心跳上报")
            end
        end
    end
end)

-- ==================== OTA远程升级任务 ====================
-- OTA回调函数（处理升级结果）
-- @param ret: 结果码（0=成功，1=连接失败，2=URL错误，3=服务器断开，4=报文错误，5=版本号格式错误）
local function ota_cb(ret)
    log.info("OTA", "升级回调，结果码:", ret)
    
    if ret == 0 then
        -- 升级成功，等待1秒后重启
        log.info("OTA", "升级包下载成功，1秒后重启...")
        sys.wait(1000)
        rtos.reboot()
    elseif ret == 1 then
        log.info("OTA", "连接失败")
    elseif ret == 2 then
        log.info("OTA", "URL错误")
    elseif ret == 3 then
        log.info("OTA", "服务器断开")
    elseif ret == 4 then
        log.info("OTA", "接收报文错误或已是最新版本")
    elseif ret == 5 then
        log.info("OTA", "版本号格式错误")
    end
end

-- OTA升级检查任务
sys.taskInit(function()
    sys.waitUntil("IP_READY")    -- 等待网络就绪
    sys.wait(2000)               -- 等待2秒稳定（确保MQTT等任务启动）
    log.info("OTA", "网络就绪，开始检查升级...")
    
    -- 请求升级检查
    libfota2.request(ota_cb)
end)
-- ==================== OTA结束 ====================

-- 启动系统任务调度
sys.run()