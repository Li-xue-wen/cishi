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
3. GPS未定位时不会发送GPS数据帧（LBS和心跳始终发送）
4. 电池电量通过ADC读取VBAT引脚，自动计算百分比
]]

PROJECT = "780EGH"
VERSION = "001.000.004"

local sys = require("sys")
local exgnss = require("exgnss")
local lbsLoc2 = require("lbsLoc2")

-- OTA远程升级模块
local libfota2 = require("libfota2")

-- 合宙IOT平台PRODUCT_KEY（用于OTA远程升级）
PRODUCT_KEY = "9gB00mTHhH6gp541Xydoh9vbBYb6nrzq"

-- LED控制引脚配置
local LED_PIN = 1
local LED_FREQUENCY = 100
local LED_DUTY_ON = 100
local led_state = false

-- 按键配置
local KEY_PIN = 20
local LONG_PRESS_DURATION = 2000  -- 长按时间阈值：2秒
local key_ready = false  -- 按键是否就绪（开机延迟后变为true）

-- 网络连接状态
local net_connected = false
local local_ip = nil

-- GPS定位状态
local gps_fixed = false
local gps_lat = nil
local gps_lng = nil
local gps_alt = nil
local gps_speed = nil
local gps_course = nil
local gps_satellites = nil

-- LBS基站定位状态
local lbs_lat = nil
local lbs_lng = nil
local lbs_time = nil

-- 电池电量状态
local battery_level = 80  -- 当前电池电量百分比
local battery_voltage = 0  -- 当前电池电压

-- 上报间隔控制变量（单位：秒）
local gps_report_interval = 60
local lbs_report_interval = 60
-- 心跳上报间隔（秒）
local heartbeat_interval = 60
-- 上报协议配置
local PROTOCOL_START = "@SAH01"
local FRAME_TYPE_GPS = "02"
local FRAME_TYPE_LBS = "07"
local FRAME_TYPE_HEARTBEAT = "01"



-- ==================== fskv配置持久化（全局模块，无需require）====================
local fskv_ready = false
-- 存储键名常量
local KV_GPS_INTERVAL = "gps_int"
local KV_LBS_INTERVAL = "lbs_int"
local KV_HEART_INTERVAL = "heart_int"

-- 初始化fskv模块
local function init_fskv()
    if fskv_ready then return true end
    if not fskv then
        log.warn("fskv", "模块不可用")
        return false
    end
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

-- 保存配置到fskv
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

-- 从fskv读取配置
local function load_config(key)
    if not fskv_ready then return nil end
    local ok, value = pcall(fskv.get, key)
    if ok and value ~= nil then
        return tonumber(value)
    end
    return nil
end

-- ==================== 经纬度转换（度分格式 → 十进制度格式，7位小数）====================
-- 输入：度分格式数值（如 3018.5654 = 30度18.5654分）
-- 输出：十进制度格式字符串（如 "30.1856547"）
local function deg_to_dd(deg, is_lng)
    if not deg or deg == 0 then
        return "0.0000000"
    end
    local abs_deg = math.abs(deg)
    local dd
    if abs_deg > 1000 then
        -- 度分格式：dddmm.mmmm 或 ddmm.mmmm
        local d = math.floor(abs_deg / 100)
        local m = abs_deg - d * 100
        dd = d + m / 60
    else
        -- 已经是十进制度格式
        dd = abs_deg
    end
    return string.format("%.7f", dd)
end

-- CRC32计算
local function calculate_crc32(data)
    local crc = crypto.crc32(data)
    return string.format("%08x", crc)
end

-- 电压历史表（用于滑动平均）
local voltageHistory = {}

-- 读取电池电量（通过ADC读取VBAT引脚）
-- Air780EGH使用adc.CH_VBAT通道
local function read_battery()
    local batV = 0
    -- 使用adc.open和adc.get方式读取
    if adc.open(adc.CH_VBAT) then
        local v = adc.get(adc.CH_VBAT)
        -- 滑动平均滤波
        table.insert(voltageHistory, v)
        if #voltageHistory > 10 then
            table.remove(voltageHistory, 1)
        end
        local sum = 0
        for _, val in ipairs(voltageHistory) do
            sum = sum + val
        end
        local filteredV = math.floor(sum / #voltageHistory)
        
        battery_voltage = filteredV / 1000  -- 转换为V
        -- 根据电压计算电量百分比（3300mV=0%, 4200mV=100%）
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

-- MQTT配置
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local client_id = "abc"
local user_name = "9linked"
local password = "9linked!@Ksp"
local mqttc = nil
local mqtt_status = false
local g_msg_count = 0
local pub_topic = "SafetyHelmet"
local sub_topic = ""

-- 网络事件处理
local function ip_ready_func(ip, adapter)
    if adapter == socket.LWIP_GP then
        net_connected = true
        local_ip = ip
        log.info("网络连接成功", "IP_READY", ip)
    end
end
local function ip_lose_func(adapter)
    if adapter == socket.LWIP_GP then
        net_connected = false
        local_ip = nil
        log.warn("网络连接断开", "IP_LOSE")
    end
end
sys.subscribe("IP_READY", ip_ready_func)
sys.subscribe("IP_LOSE", ip_lose_func)

-- GPS状态处理
local function gnss_state(event, ticks)
    log.info("GPS", "状态变化", event)
    if event == "FIXED" then
        gps_fixed = true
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
    elseif event == "LOSE" then
        gps_fixed = false
        log.warn("GPS定位丢失")
    end
end
sys.subscribe("GNSS_STATE", gnss_state)

-- 系统初始化任务（加载保存的配置）
sys.taskInit(function()
    sys.wait(100)
    -- 初始化fskv并加载保存的配置
    init_fskv()
    
    -- 加载保存的上报间隔配置
    local saved_gps = load_config(KV_GPS_INTERVAL)
    if saved_gps ~= nil and saved_gps >= 0 and saved_gps <= 300 then
        gps_report_interval = saved_gps
        log.info("Config", "恢复GPS间隔:", gps_report_interval)
    end
    
    local saved_lbs = load_config(KV_LBS_INTERVAL)
    if saved_lbs ~= nil and saved_lbs >= 0 and saved_lbs <= 300 then
        lbs_report_interval = saved_lbs
        log.info("Config", "恢复LBS间隔:", lbs_report_interval)
    end
    
    local saved_heart = load_config(KV_HEART_INTERVAL)
    if saved_heart ~= nil and saved_heart >= 0 and saved_heart <= 300 then
        heartbeat_interval = saved_heart
        log.info("Config", "恢复心跳间隔:", heartbeat_interval)
    end
    log.info("Config", "配置初始化完成", "GPS:", gps_report_interval, "LBS:", lbs_report_interval, "Heart:", heartbeat_interval)
end)

-- LED+按键初始化任务
sys.taskInit(function()
    sys.wait(100)
    -- 确保LED默认关闭（duty=0表示关闭）
    pwm.open(LED_PIN, LED_FREQUENCY, 0)
    led_state = false
    if gpio.debounce then
        gpio.debounce(KEY_PIN, 10)
    end
    gpio.setup(KEY_PIN, function()
        local level = gpio.get(KEY_PIN)
        if level == 0 then
            -- 按键按下，启动长按检测任务
            sys.taskInit(function()
                local press_time = 0
                while gpio.get(KEY_PIN) == 0 and press_time < LONG_PRESS_DURATION do
                    sys.wait(100)
                    press_time = press_time + 100
                end
                -- 检测按键是否仍按下且达到长按时间
                if gpio.get(KEY_PIN) == 0 and press_time >= LONG_PRESS_DURATION then
                    log.info("KEY", "长按关机触发")
                    log.info("KEY", "执行关机...")
                    pm.shutdown()
                end
            end)
        else
            -- 按键释放，短按：控制LED（仅在按键就绪后）
            if key_ready then
                led_state = not led_state
                if led_state then
                    pwm.close(LED_PIN)
                    pwm.open(LED_PIN, LED_FREQUENCY, LED_DUTY_ON)
                else
                    pwm.close(LED_PIN)
                    pwm.open(LED_PIN, LED_FREQUENCY, 0)
                end
                log.info("KEY", "短按，LED状态:", led_state)
            else
                log.info("KEY", "按键尚未就绪，请等待开机延迟")
            end
        end
    end, gpio.PULLUP)
    log.info("LED/KEY初始化完成")
    -- 开机延迟3秒后按键就绪
    sys.wait(3000)
    key_ready = true
    log.info("KEY", "按键就绪，可以控制LED")
end)

-- LBS基站定位采集任务（每分钟采集一次）
sys.taskInit(function()
    while not socket.adapter(socket.dft()) do
        sys.waitUntil("IP_READY", 1000)
    end
    log.info("LBS", "网络就绪，开始基站定位采集")
    while true do
        mobile.reqCellInfo(15)
        sys.waitUntil("CELL_INFO_UPDATE", 3000)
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
        sys.wait(60000)
    end
end)

-- MQTT连接函数
function mqttConnect()
    if mqttc ~= nil and mqtt_status then
        sys.publish("mqtt_pub", "close")
    end
    client_id = mobile.imei() or "air780egh_test"
    sub_topic = client_id
    log.info("mqtt", "pub topic", pub_topic, "sub topic", sub_topic)
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl)
    if not mqttc then
        log.error("MQTT", "创建客户端失败")
        return
    end
    mqttc:auth(client_id, user_name, password)
    mqttc:autoreconn(true, 3000)
    mqttc:on(function(mqtt_client, event, data, payload)
        log.info("mqtt", "event", event, data or "", payload or "")
        if event == "conack" then
            mqtt_status = true
            mqtt_client:subscribe(sub_topic)
            log.info("MQTT", "连接成功，已订阅: " .. sub_topic)
            sys.publish("mqtt_conack")
        elseif event == "suback" then
            log.info("MQTT", "订阅成功")
        elseif event == "recv" then
            log.info("mqtt", "downlink", "topic", data, "payload", payload)
            if payload and type(payload) == "string" then
                local gps_cmd = payload:match("AT%+GPSTIMESET=(%d+)")
                if gps_cmd then
                    local interval = tonumber(gps_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        gps_report_interval = interval
                        save_config(KV_GPS_INTERVAL, interval)
                        log.info("MQTT", "设置GPS上报间隔", gps_report_interval, "秒")
                    else
                        log.warn("MQTT", "无效的GPS间隔", interval)
                    end
                end
                local lbs_cmd = payload:match("AT%+LBSTIMESET=(%d+)")
                if lbs_cmd then
                    local interval = tonumber(lbs_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        lbs_report_interval = interval
                        save_config(KV_LBS_INTERVAL, interval)
                        log.info("MQTT", "设置LBS上报间隔", lbs_report_interval, "秒")
                    else
                        log.warn("MQTT", "无效的LBS间隔", interval)
                    end
                end
                -- 心跳间隔配置
                local heart_cmd = payload:match("AT%+HEARTTIMESET=(%d+)")
                if heart_cmd then
                    local interval = tonumber(heart_cmd)
                    if interval and interval >= 0 and interval <= 300 then
                        heartbeat_interval = interval
                        save_config(KV_HEART_INTERVAL, interval)
                        log.info("MQTT", "设置心跳上报间隔", heartbeat_interval, "秒")
                    else
                        log.warn("MQTT", "无效的心跳间隔", interval)
                    end
                end
            end
        elseif event == "sent" then
            log.info("MQTT", "消息发送成功")
        elseif event == "disconnect" then
            mqtt_status = false
            log.warn("MQTT", "连接断开")
        end
    end)
    mqttc:connect()
    sys.waitUntil("mqtt_conack", 30000)
    while true do
        local ret, topic, data, qos = sys.waitUntil("mqtt_pub", 300000)
        if ret then
            if topic == "close" then break end
            if mqttc and mqtt_status then
                local recQos = mqttc:publish(topic, data, qos or 1)
                if recQos then
                    g_msg_count = g_msg_count + 1
                end
            end
        end
    end
    mqtt_status = false
    if mqttc then
        mqttc:close()
        mqttc = nil
    end
end

-- MQTT连接管理任务
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    sys.wait(2000)
    while true do
        mqttConnect()
        log.info("MQTT", "连接断开，3秒后重连...")
        sys.wait(3000)
    end
end)

-- ==================== GPS数据上报任务（唯一修改处：增加 gps_fixed 判断） ====================
sys.taskInit(function()
    while true do
        local interval = gps_report_interval
        if interval > 0 then
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end
            sys.wait(interval * 1000)
            if mqtt_status then
                -- 仅当 GPS 已定位时才发送 GPS 数据帧
                if gps_fixed then
                    local imei = mobile.imei() or "000000000000000"
                    local lat_str = deg_to_dd(gps_lat, false)
                    local lat_hemisphere = (gps_lat or 0) >= 0 and "N" or "S"
                    local lng_str = deg_to_dd(gps_lng, true)
                    local lng_hemisphere = (gps_lng or 0) >= 0 and "E" or "W"
                    local gps_speed_knots = (gps_speed or 0) * 1.94384
                    local speed_str = string.format("%.1f", math.min(math.max(gps_speed_knots, 0), 999.9))
                    local course_str = string.format("%.1f", math.min(math.max(gps_course or 0, 0), 359.9))
                    local data_part = string.format("%s,%s,%s,%s,%s,%s",
                        lat_str, lat_hemisphere, lng_str, lng_hemisphere, speed_str, course_str)
                    local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_GPS, data_part)
                    local crc = calculate_crc32(crc_data)
                    local gps_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_GPS, data_part, crc)
                    sys.publish("mqtt_pub", pub_topic, gps_msg, 1)
                    log.info("MQTT", "发送GPS数据", "间隔", interval, "秒")
                else
                    log.info("MQTT", "GPS未定位，本次不上报")
                end
            else
                log.info("MQTT", "未连接，跳过GPS上报")
            end
        else
            sys.wait(1000)
        end
    end
end)
-- ========================================================================================

-- LBS数据上报任务（不变）
sys.taskInit(function()
    while true do
        local interval = lbs_report_interval
        if interval > 0 then
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end
            sys.wait(interval * 1000)
            if mqtt_status then
                local imei = mobile.imei() or "000000000000000"
                local lbs_lat_str = string.format("%.7f", lbs_lat or 0)
                local lbs_lng_str = string.format("%.7f", lbs_lng or 0)
                local data_part = string.format("%s,%s", lbs_lat_str, lbs_lng_str)
                local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_LBS, data_part)
                local crc = calculate_crc32(crc_data)
                local lbs_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_LBS, data_part, crc)
                sys.publish("mqtt_pub", pub_topic, lbs_msg, 1)
                log.info("MQTT", "发送LBS数据", "间隔", interval, "秒")
            else
                log.info("MQTT", "未连接，跳过LBS上报")
            end
        else
            sys.wait(1000)
        end
    end
end)

-- 状态打印任务
sys.taskInit(function()
    sys.wait(3000)
    log.info("========== 4G+GPS+MQTT测试开始（GPS仅定位成功上报） ==========")
    while true do
        local ip, netmask, gateway = socket.localIP(socket.LWIP_GP)
        log.info("---------- 4G网络状态 ----------")
        log.info("网络连接", net_connected and "已连接" or "未连接", "IP", ip or "无")
        log.info("IMEI", mobile.imei() or "无", "ICCID", mobile.iccid() or "无")
        log.info("CSQ", mobile.csq() or 0, "RSRP", mobile.rsrp() or 0, "dBm")
        log.info("---------- GPS状态 ----------")
        log.info("定位", gps_fixed and "已定位" or "未定位")
        log.info("经纬度", gps_lat and string.format("%.6f", gps_lat) or "无", gps_lng and string.format("%.6f", gps_lng) or "无")
        log.info("速度", gps_speed and string.format("%.2f", gps_speed) or "无", "km/h")
        log.info("卫星数", gps_satellites or 0)
        log.info("---------- LBS最新定位 ----------")
        log.info("基站定位", lbs_lat and string.format("%.6f", lbs_lat) or "无", lbs_lng and string.format("%.6f", lbs_lng) or "无")
        log.info("---------- 上报配置 ----------")
        log.info("GPS上报间隔", gps_report_interval, "秒", (gps_report_interval == 0 and "【已停止】" or ""))
        log.info("LBS上报间隔", lbs_report_interval, "秒", (lbs_report_interval == 0 and "【已停止】" or ""))
        log.info("心跳上报间隔", heartbeat_interval, "秒", (heartbeat_interval == 0 and "【已停止】" or ""))
        log.info("MQTT状态", mqtt_status and "已连接" or "未连接", "已发消息数", g_msg_count)
        log.info("--------------------------------")
        sys.wait(3000)
    end
end)

-- GPS模块初始化
sys.taskInit(function()
    while not net_connected do
        sys.wait(1000)
    end
    log.info("========== GPS初始化开始 ==========")
    local gnssotps = { gnssmode = 1, agps_enable = true, debug = false }
    exgnss.setup(gnssotps)
    exgnss.open(exgnss.DEFAULT, {tag = "helmet_gps"})
    log.info("GPS已启动，等待定位...")
end)

-- 心跳数据上报任务
sys.taskInit(function()
    while not socket.adapter(socket.dft()) do
        sys.wait(1000)
    end
    log.info("========== 心跳任务启动 ==========")
    while true do
        local interval = heartbeat_interval
        -- 心跳间隔为0时，不上报，等待1秒后重新检查
        if interval <= 0 then
            sys.wait(5000)
            log.info("MQTT", "心跳上报已停止")
        else
            if interval > 300 then interval = 300 end
            sys.wait(interval * 1000)
            if mqtt_status then
                read_battery()
                local imei = mobile.imei() or "000000000000000"
                local battery = battery_level
                local csq = mobile.csq() or 0
                local iccid = mobile.iccid() or "00000000000000000000"
                local gps_flag = gps_fixed and "A" or "V"
                local data_part = string.format("%d,%d,%s,%s", battery, csq, iccid, gps_flag)
                local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_HEARTBEAT, data_part)
                local crc = calculate_crc32(crc_data)
                local heartbeat_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_HEARTBEAT, data_part, crc)
                sys.publish("mqtt_pub", pub_topic, heartbeat_msg, 1)
                log.info("MQTT", "发送心跳数据", "电量", battery, "信号", csq, "GPS", gps_flag)
            else
                log.info("MQTT", "未连接，跳过心跳上报")
            end
        end
    end
end)

-- ==================== OTA远程升级任务 ====================
local function ota_cb(ret)
    log.info("OTA", "升级回调，结果码:", ret)
    -- 0:成功 1:连接服务器失败 2:URL错误 3:服务器断开 4:报文错误 5:版本号格式错误
    if ret == 0 then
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

sys.taskInit(function()
    sys.waitUntil("IP_READY")
    sys.wait(2000)   -- 等待MQTT等任务稳定
    log.info("OTA", "网络就绪，开始检查升级...")
    libfota2.request(ota_cb)
end)
-- ==================== OTA结束 ====================

sys.run()