-- 定位模块测试项目 - Air700ECH + EWM108-GN06B
-- 新增MQTT功能：每10秒上报定位数据
PROJECT = "GPS_TEST"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

-- 引入系统库
_G.sys = require("sys")
_G.sysplus = require("sysplus")

-- ==================== 硬件配置 ====================
local LED_GREEN = 7    -- 绿灯引脚
local LED_RED = 20     -- 红灯引脚  
local GPS_PWR_EN = 22  -- GPS模块供电使能引脚
-- ==================== 按键功能已禁用 ====================
-- local BTN_PIN_1 = 9    -- SPI0_MOSI复用为GPIO9（硬件引脚35）
-- local BTN_PIN_2 = 26   -- CAN_TXD复用为GPIO26（硬件引脚37）

-- ==================== GPS配置 ====================
local GPS_UART = 2     -- 使用串口2
local GPS_BAUD = 9600
local AGPS_ENABLE = true  -- 启用AGPS加速定位

-- ==================== MQTT配置 ====================
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local client_id = "abc"
local user_name = "9linked"
local password = "9linked!@Ksp"
local pub_topic = "SafetyHelmet"
local sub_topic = ""

local mqttc = nil
local mqtt_status = false
local g_msg_count = 0

-- ==================== 全局状态 ====================
local gps_fixed = false
local gps_lat = 0
local gps_lng = 0
local gps_sats = 0
local gps_speed = 0

-- ==================== 按键功能已禁用 ====================
-- local btn1_press_count = 0
-- local btn1_multi_timer = nil
-- local btn1_poweroff_timer = nil
-- local btn2_press_count = 0
-- local btn2_multi_timer = nil
-- local btn2_poweroff_timer = nil
-- local click_interval = 2000

-- ==================== 初始化LED ====================
gpio.setup(LED_GREEN, 0, gpio.PULLUP)
gpio.setup(LED_RED, 0, gpio.PULLUP)
gpio.setup(GPS_PWR_EN, 1)
log.info("电源", "定位模块供电已使能 (GPIO22=3.3V)")

-- ==================== LED闪烁函数 ====================
local function blink_led(pin, count, duration)
    if count <= 0 then return end
    local blink_state = 0
    local blink_count = count * 2
    local blink_timer = nil
    
    blink_timer = sys.timerLoopStart(function()
        blink_state = blink_state + 1
        if blink_state <= blink_count then
            gpio.set(pin, blink_state % 2)
        else
            sys.timerStop(blink_timer)
        end
    end, duration)
end

-- ==================== AGPS下载星历功能 ====================
local function download_agps()
    log.info("AGPS", "开始下载星历数据...")
    
    -- 等待网络就绪
    while not socket.adapter() do
        log.warn("AGPS", "等待网络连接...")
        local result = sys.waitUntil("IP_READY", 30000)
        if result == false then
            log.warn("AGPS", "等待网络超时")
            return false
        end
    end
    
    -- 检查星历文件是否需要更新
    local now = os.time()
    local agps_time = tonumber(io.readFile("/agps_tm") or "0") or 0
    
    -- 星历有效期：北斗1小时，GPS 4小时
    if now - agps_time < 3600 and io.fileSize("/agps.dat") > 1024 then
        log.info("AGPS", "星历数据有效，无需更新")
        return true
    end
    
    -- 下载星历文件（全星座）
    local url = "http://download.openluat.com/9501-xingli/HXXT_GPS_BDS_AGNSS_DATA.dat"
    log.info("AGPS", "下载星历: " .. url)
    
    local code = http.request("GET", url, nil, nil, {dst="/agps.dat"}).wait()
    if code and code == 200 then
        log.info("AGPS", "星历下载成功")
        io.writeFile("/agps_tm", tostring(now))
        return true
    else
        log.error("AGPS", "星历下载失败: " .. tostring(code))
        return false
    end
end

-- ==================== 写入星历到GPS模块 ====================
local function write_agps_to_gps()
    local agps_data = io.readFile("/agps.dat")
    if not agps_data or #agps_data < 1024 then
        log.warn("AGPS", "星历数据无效")
        return false
    end
    
    log.info("AGPS", "写入星历数据到GPS模块，长度: " .. #agps_data)
    
    -- 分块写入星历数据
    for offset = 1, #agps_data, 512 do
        local chunk = agps_data:sub(offset, offset + 511)
        uart.write(GPS_UART, chunk)
        sys.wait(100)  -- 每512字节等待100ms
    end
    
    log.info("AGPS", "星历数据写入完成")
    return true
end

-- ==================== 写入参考位置和时间 ====================
local function write_aid_data()
    -- 写入参考时间
    local date = os.date("!*t")
    if date.year > 2023 then
        local time_str = string.format("$AIDTIME,%d,%d,%d,%d,%d,%d,000",
            date.year, date.month, date.day, date.hour, date.min, date.sec)
        log.info("AGPS", "写入参考时间: " .. time_str)
        uart.write(GPS_UART, time_str .. "\r\n")
        sys.wait(20)
    end
    
    -- 写入参考位置（使用上次保存的位置或默认位置）
    local loc_str = io.readFile("/last_loc")
    local lat, lng = 31.2304, 121.4737  -- 默认上海位置
    
    if loc_str then
        local jdata = json.decode(loc_str)
        if jdata and jdata.lat then
            lat, lng = jdata.lat, jdata.lng
        end
    end
    
    local pos_str = string.format("$AIDPOS,%.7f,%s,%.7f,%s,1.0\r\n",
        math.abs(lat), lat >= 0 and 'N' or 'S',
        math.abs(lng), lng >= 0 and 'E' or 'W')
    log.info("AGPS", "写入参考位置: " .. pos_str)
    uart.write(GPS_UART, pos_str)
end

-- ==================== 按键功能已禁用 ====================
-- local function btn1_handler() ... end
-- local function btn2_handler() ... end
-- local function init_buttons() ... end

-- ==================== 解析NMEA RMC语句 ====================
local function parse_rmc(data)
    local time, status, lat, lat_dir, lng, lng_dir, speed = 
        data:match("%$GNRMC,([%d%.]+),([AV]),([%d%.]+),([NS]),([%d%.]+),([EW]),([%d%.]*)")
    
    if not status then
        time, status, lat, lat_dir, lng, lng_dir, speed = 
            data:match("%$GPRMC,([%d%.]+),([AV]),([%d%.]+),([NS]),([%d%.]+),([EW]),([%d%.]*)")
    end
    
    if status == "A" then
        gps_fixed = true
        local lat_deg = math.floor(tonumber(lat) / 100)
        local lat_min = tonumber(lat) % 100
        gps_lat = lat_deg + lat_min / 60
        if lat_dir == "S" then gps_lat = -gps_lat end
        
        local lng_deg = math.floor(tonumber(lng) / 100)
        local lng_min = tonumber(lng) % 100
        gps_lng = lng_deg + lng_min / 60
        if lng_dir == "W" then gps_lng = -gps_lng end
        
        gps_speed = tonumber(speed) or 0
        
        -- 保存定位成功的位置（用于下次AGPS参考）
        local loc_str = string.format('{"lat":%.5f,"lng":%.5f}', gps_lat, gps_lng)
        io.writeFile("/last_loc", loc_str)
        
        log.info("GPS定位成功", string.format("纬度:%.5f, 经度:%.5f, 速度:%.2f节", gps_lat, gps_lng, gps_speed))
    else
        gps_fixed = false
    end
end

-- ==================== 解析NMEA GSV语句 ====================
local function parse_gsv(data)
    local total_sats = data:match("%$G[NP]GSV,%d+,%d+,(%d+)")
    if total_sats then
        gps_sats = tonumber(total_sats)
    end
end

-- ==================== 初始化GPS模块 ====================
local function init_gps()
    log.info("GPS", "初始化外部GPS模块")
    sys.wait(200)
    
    uart.setup(GPS_UART, GPS_BAUD, 8, 1, uart.NONE, uart.LSB, 1024)
    
    -- 启用AGPS快速定位
    if AGPS_ENABLE then
        log.info("GPS", "启用AGPS快速定位")
        
        -- 下载星历数据
        if download_agps() then
            -- 写入星历到GPS模块
            write_agps_to_gps()
            -- 写入参考时间和位置
            write_aid_data()
            
            log.info("GPS", "AGPS辅助定位已启用，定位速度将大幅提升")
            blink_led(LED_GREEN, 3, 200)  -- 绿灯闪3次表示AGPS就绪
        else
            log.warn("GPS", "AGPS下载失败，使用普通定位模式")
        end
    end
    
    uart.on(GPS_UART, "receive", function(id, len)
        local data = uart.read(id, len)
        if data and #data > 0 then
            log.info("GPS原始数据", data)
            for line in data:gmatch("[^\r\n]+") do
                if line:find("%$G") then
                    if line:find("GNRMC") or line:find("GPRMC") then
                        parse_rmc(line)
                    elseif line:find("GNGSV") or line:find("GPGSV") then
                        parse_gsv(line)
                    end
                end
            end
        end
    end)
    log.info("GPS", "串口监听已启动")
end

-- ==================== MQTT连接函数 ====================
local function mqtt_connect()
    log.info("MQTT", "正在连接到 " .. mqtt_host .. ":" .. mqtt_port)
    
    -- 使用mqtt.create() API（兼容当前固件版本）
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl)
    
    mqttc:auth(client_id, user_name, password)
    mqttc:autoreconn(true, 3000)  -- 自动重连机制
    
    mqttc:on(function(mqtt_client, event, data, payload)
        log.info("MQTT", "event", event, data)
        
        if event == "conack" then
            log.info("MQTT", "连接成功")
            mqtt_status = true
            blink_led(LED_GREEN, 2, 200)
            
            if sub_topic and sub_topic ~= "" then
                mqtt_client:subscribe({[sub_topic]=0})
                log.info("MQTT", "已订阅主题: " .. sub_topic)
            end
        elseif event == "recv" then
            log.info("MQTT", "收到消息: " .. data .. " -> " .. payload)
        elseif event == "sent" then
            log.debug("MQTT", "消息已发送")
        end
    end)
    
    mqttc:connect()
end

-- ==================== 定位数据上报任务 ====================
sys.taskInit(function()
    while true do
        sys.wait(10000)  -- 每10秒上报一次
        
        if mqtt_status then
            local gps_data = string.format(
                '{"type":"location","lat":%.5f,"lng":%.5f,"sats":%d,"speed":%.2f,"status":"%s","time":"%s"}',
                gps_lat, gps_lng, gps_sats, gps_speed,
                gps_fixed and "fixed" or "unfixed",
                os.date("%Y-%m-%d %H:%M:%S")
            )
            
            local ok, err = mqttc:publish(pub_topic, gps_data, 1)
            if ok then
                g_msg_count = g_msg_count + 1
                log.info("MQTT", "第" .. g_msg_count .. "次上报定位数据: " .. gps_data)
            else
                log.info("MQTT", "上报失败: " .. err)
            end
        else
            log.info("MQTT", "未连接，跳过上报")
        end
    end
end)

-- ==================== 状态指示灯任务 ====================
sys.taskInit(function()
    while true do
        sys.wait(3000)
        
        log.info("LED状态", "绿灯闪一次 - 系统运行正常")
        gpio.set(LED_GREEN, 0)
        sys.wait(300)
        gpio.set(LED_GREEN, 1)
        
        if gps_fixed then
            log.info("LED状态", "红灯闪两次 - GPS已定位")
            gpio.set(LED_RED, 0)
            sys.wait(300)
            gpio.set(LED_RED, 1)
            sys.wait(300)
            gpio.set(LED_RED, 0)
            sys.wait(300)
            gpio.set(LED_RED, 1)
        else
            log.info("LED状态", "红灯闪一次 - GPS未定位")
            gpio.set(LED_RED, 0)
            sys.wait(500)
            gpio.set(LED_RED, 1)
        end
    end
end)

-- ==================== GPS状态打印任务 ====================
sys.taskInit(function()
    while true do
        sys.wait(1000)
        log.info("GPS状态", gps_fixed and "已定位" or "未定位")
        log.info("GPS信息", string.format("卫星:%d | 纬度:%.5f | 经度:%.5f | 速度:%.2f节", 
            gps_sats, gps_lat, gps_lng, gps_speed))
    end
end)

-- ==================== 系统初始化任务 ====================
sys.taskInit(function()
    log.info("系统", "正在初始化...")
    log.info("LED", "初始化完成 - 绿灯:GPIO" .. LED_GREEN .. ", 红灯:GPIO" .. LED_RED)
    
    sys.wait(2000)
    
    -- init_buttons()  -- 按键功能已禁用
    init_gps()
    
    log.info("系统", "初始化完成！")
    log.info("系统", "等待网络连接...")
    
    -- 等待2秒后直接尝试连接MQTT（由MQTT连接函数处理重连逻辑）
    sys.wait(2000)
    log.info("网络", "开始连接MQTT...")
    
    mqtt_connect()
end)

-- ==================== 启动系统主循环 ====================
sys.run()