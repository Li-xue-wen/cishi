--[[
@module  led_blink_app
@summary QMC5883P/QMC5883L/HMC5883L 磁力计测试（带MQTT上报）
@version 1.0
@date    2025.11.21
@author  LuatOS
@usage
本demo演示的核心功能为：
1、自动检测芯片类型(QMC5883L/QMC5883P/HMC5883L)
2、每秒采样10次，计算平均值
3、通过MQTT上报XYZ平均值（格式：@SAH01,IMEI,帧类型,数据,CRC*）
]]

-- MQTT配置
local mqtt_host = "116.62.161.117"
local mqtt_port = 1883
local mqtt_isssl = false
local user_name = "9linked"
local password = "9linked!@Ksp"
local pub_topic = "SafetyHelmet"

-- 上报协议配置（参考安全头盔最新版）
local PROTOCOL_START = "@SAH01"           -- 协议起始标识
local FRAME_TYPE_MAG = "08"               -- 磁力计数据帧类型

local mqttc = nil
local mqtt_status = false
local device_id = nil

-- 计算CRC32校验
local function calculate_crc32(data)
    local crc = crypto.crc32(data)
    return string.format("%08x", crc)
end

-- 初始化MQTT连接
local function mqtt_init()
    log.info("MQTT", "初始化MQTT...")
    
    if mobile then
        device_id = mobile.imei()
    else
        device_id = mcu.unique_id():toHex()
    end
    
    log.info("MQTT", "设备ID:", device_id)
    
    mqttc = mqtt.create(nil, mqtt_host, mqtt_port, mqtt_isssl)
    mqttc:auth(device_id, user_name, password)
    mqttc:autoreconn(true, 3000)
    
    mqttc:on(function(mqtt_client, event, data, payload)
        if event == "conack" then
            log.info("MQTT", "连接成功")
            mqtt_status = true
            sys.publish("mqtt_conack")
        elseif event == "recv" then
            log.info("MQTT", "收到消息:", data, #payload)
        end
    end)
    
    mqttc:connect()
end

-- 上报XYZ平均值（按照安全头盔协议格式）
local function report_mag_avg(x, y, z)
    if not mqtt_status or not mqttc then
        log.warn("MQTT", "未连接，跳过上报")
        return false
    end
    
    local imei = mobile.imei() or "000000000000000"
    
    -- 组装数据部分：X,Y,Z（单位：LSB）
    local data_part = string.format("%d,%d,%d", x, y, z)
    
    -- 计算CRC32校验
    local crc_data = string.format("%s,%s,%s", imei, FRAME_TYPE_MAG, data_part)
    local crc = calculate_crc32(crc_data)
    
    -- 组装完整消息帧：@SAH01,IMEI,帧类型,数据,CRC*
    local mag_msg = string.format("%s,%s,%s,%s,%s*", PROTOCOL_START, imei, FRAME_TYPE_MAG, data_part, crc)
    
    log.info("MQTT", "上报数据:", mag_msg)
    
    mqttc:publish(pub_topic, mag_msg, 1)
    return true
end

-- 等待联网并初始化MQTT
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    log.info("MQTT", "网络已就绪")
    mqtt_init()
end)

-- 芯片类型枚举
local CHIP_TYPE = {
    UNKNOWN = 0,
    QMC5883L = 1,    -- ID: 0x80, 地址: 0x0D
    QMC5883P = 2,    -- ID: 0xFF, 地址: 0x2C
    HMC5883L = 3,    -- ID: 0x48, 地址: 0x1E
}

-- 各芯片的寄存器定义
local REG_MAP = {
    [CHIP_TYPE.QMC5883L] = {
        ID = 0x00,
        X_LSB = 0x01, X_MSB = 0x02,
        Y_LSB = 0x03, Y_MSB = 0x04,
        Z_LSB = 0x05, Z_MSB = 0x06,
        CTRL1 = 0x0A, CTRL2 = 0x0B,
        addr = 0x0D,
        chip_id = 0x80,
    },
    [CHIP_TYPE.QMC5883P] = {
        ID = 0x00,
        X_LSB = 0x01, X_MSB = 0x02,
        Y_LSB = 0x03, Y_MSB = 0x04,
        Z_LSB = 0x05, Z_MSB = 0x06,
        CTRL1 = 0x0A, CTRL2 = 0x0B,
        addr = 0x2C,
        chip_id = 0xFF,
    },
    [CHIP_TYPE.HMC5883L] = {
        ID_A = 0x0A, ID_B = 0x0B, ID_C = 0x0C,
        X_MSB = 0x03, X_LSB = 0x04,
        Z_MSB = 0x05, Z_LSB = 0x06,
        Y_MSB = 0x07, Y_LSB = 0x08,
        CTRL1 = 0x00, CTRL2 = 0x01,
        MODE = 0x02,
        addr = 0x1E,
        chip_id = 0x48,
    },
}

-- 全局变量
local g_chip_type = CHIP_TYPE.UNKNOWN
local g_reg = nil
local g_i2c_id = 0

-- 平均值计算缓存
local g_avg_buffer = {
    samples = {},
    max_samples = 10,
    index = 0
}

-- 添加样本到缓冲区
local function add_sample(raw)
    g_avg_buffer.index = g_avg_buffer.index + 1
    if g_avg_buffer.index > g_avg_buffer.max_samples then
        g_avg_buffer.index = 1
    end
    g_avg_buffer.samples[g_avg_buffer.index] = {x = raw.x, y = raw.y, z = raw.z}
end

-- 计算缓冲区中样本的平均值
local function calculate_average()
    local count = #g_avg_buffer.samples
    if count == 0 then
        return nil
    end
    
    local sum_x, sum_y, sum_z = 0, 0, 0
    for i = 1, count do
        local s = g_avg_buffer.samples[i]
        if s then
            sum_x = sum_x + s.x
            sum_y = sum_y + s.y
            sum_z = sum_z + s.z
        end
    end
    
    return {
        x = sum_x / count,
        y = sum_y / count,
        z = sum_z / count
    }
end

-- I2C写寄存器
local function i2c_write_reg(addr, reg, val)
    return i2c.send(g_i2c_id, addr, {reg, val})
end

-- I2C读寄存器
local function i2c_read_reg(addr, reg, len)
    i2c.send(g_i2c_id, addr, reg)
    sys.wait(5)
    return i2c.recv(g_i2c_id, addr, len)
end

-- 获取芯片类型名称
local function get_chip_name()
    if g_chip_type == CHIP_TYPE.QMC5883L then
        return "QMC5883L"
    elseif g_chip_type == CHIP_TYPE.QMC5883P then
        return "QMC5883P"
    elseif g_chip_type == CHIP_TYPE.HMC5883L then
        return "HMC5883L"
    else
        return "UNKNOWN"
    end
end

-- 检测芯片类型
local function detect_chip()
    log.info("MAG", "正在检测芯片类型...")
    
    -- 尝试检测QMC5883L (地址0x0D)
    local id = i2c_read_reg(0x0D, 0x00, 1)
    if id and #id == 1 then
        local chip_id = id:byte(1)
        log.info("MAG", "检测地址0x0D, ID=0x" .. string.format("%02X", chip_id))
        if chip_id == 0x80 then
            g_chip_type = CHIP_TYPE.QMC5883L
            g_reg = REG_MAP[CHIP_TYPE.QMC5883L]
            log.info("MAG", "检测到 " .. get_chip_name())
            return true
        end
    end
    
    -- 尝试检测QMC5883P (地址0x2C)
    id = i2c_read_reg(0x2C, 0x00, 1)
    if id and #id == 1 then
        local chip_id = id:byte(1)
        log.info("MAG", "检测地址0x2C, ID=0x" .. string.format("%02X", chip_id))
        if chip_id ~= 0 then
            g_chip_type = CHIP_TYPE.QMC5883P
            g_reg = REG_MAP[CHIP_TYPE.QMC5883P]
            log.info("MAG", "检测到 " .. get_chip_name())
            return true
        end
    end
    
    -- 尝试检测HMC5883L (地址0x1E)
    id = i2c_read_reg(0x1E, 0x0A, 3)
    if id and #id == 3 then
        if id:byte(1) == 0x48 and id:byte(2) == 0x34 and id:byte(3) == 0x33 then
            g_chip_type = CHIP_TYPE.HMC5883L
            g_reg = REG_MAP[CHIP_TYPE.HMC5883L]
            log.info("MAG", "检测到 " .. get_chip_name())
            return true
        end
    end
    
    log.error("MAG", "无法识别芯片类型!")
    return false
end

-- 初始化传感器
local function mag_init()
    log.info("MAG", "初始化芯片...")
    
    if g_chip_type == CHIP_TYPE.QMC5883L then
        -- QMC5883L: OSR=2, ODR=100Hz, 连续模式, ±2G
        i2c_write_reg(g_reg.addr, g_reg.CTRL1, 0x2D)
        sys.wait(5)
        i2c_write_reg(g_reg.addr, g_reg.CTRL2, 0x00)
        sys.wait(5)
        
    elseif g_chip_type == CHIP_TYPE.QMC5883P then
        -- QMC5883P: OSR=4, ODR=200Hz, 连续模式, ±8G
        i2c_write_reg(g_reg.addr, g_reg.CTRL1, 0x1F)
        sys.wait(5)
        i2c_write_reg(g_reg.addr, g_reg.CTRL2, 0x08)
        sys.wait(5)
        i2c_write_reg(g_reg.addr, 0x29, 0x06)
        sys.wait(5)
        
    elseif g_chip_type == CHIP_TYPE.HMC5883L then
        -- HMC5883L: 8倍采样, 15Hz, 正常模式
        i2c_write_reg(g_reg.addr, g_reg.CTRL1, 0x70)
        sys.wait(5)
        i2c_write_reg(g_reg.addr, g_reg.CTRL2, 0x20)
        sys.wait(5)
        i2c_write_reg(g_reg.addr, g_reg.MODE, 0x00)
        sys.wait(5)
    end
    
    log.info("MAG", "初始化成功!")
    return true
end

-- 读取原始数据
local function read_raw()
    if g_chip_type == CHIP_TYPE.UNKNOWN or not g_reg then
        return nil
    end
    
    local data
    
    if g_chip_type == CHIP_TYPE.HMC5883L then
        data = i2c_read_reg(g_reg.addr, g_reg.X_MSB, 6)
        if not data or #data ~= 6 then return nil end
        
        local raw = {
            x = (data:byte(1) << 8) | data:byte(2),
            z = (data:byte(3) << 8) | data:byte(4),
            y = (data:byte(5) << 8) | data:byte(6)
        }
        
        raw.x = (raw.x > 32767) and (raw.x - 65536) or raw.x
        raw.y = (raw.y > 32767) and (raw.y - 65536) or raw.y
        raw.z = (raw.z > 32767) and (raw.z - 65536) or raw.z
        
        return raw
    else
        data = i2c_read_reg(g_reg.addr, g_reg.X_LSB, 6)
        if not data or #data ~= 6 then return nil end
        
        local raw = {
            x = (data:byte(2) << 8) | data:byte(1),
            y = (data:byte(4) << 8) | data:byte(3),
            z = (data:byte(6) << 8) | data:byte(5)
        }
        
        raw.x = (raw.x > 32767) and (raw.x - 65536) or raw.x
        raw.y = (raw.y > 32767) and (raw.y - 65536) or raw.y
        raw.z = (raw.z > 32767) and (raw.z - 65536) or raw.z
        
        return raw
    end
end

-- 测试任务
sys.taskInit(function()
    sys.wait(1000)
    
    -- I2C初始化
    if i2c.setup(g_i2c_id, i2c.SLOW) ~= 1 then
        log.error("MAG", "I2C初始化失败")
        return
    end
    
    -- 检测芯片
    if not detect_chip() then
        log.error("MAG", "芯片检测失败，请检查接线")
        return
    end
    
    -- 初始化传感器
    if not mag_init() then
        log.error("MAG", "初始化失败")
        return
    end
    
    log.info("MAG", "芯片类型: " .. get_chip_name())
    
    log.info("MAG", "等待MQTT连接...")
    sys.waitUntil("mqtt_conack")
    
    log.info("MAG", "开始读取数据... (每秒采样10次，计算平均值)")
    
    -- 循环读取
    local sample_count = 0
    while true do
        local raw = read_raw()
        if raw then
            -- 添加到平均值缓冲区
            add_sample(raw)
            sample_count = sample_count + 1
            
            -- 每10个样本计算一次平均值
            if sample_count >= g_avg_buffer.max_samples then
                local avg = calculate_average()
                if avg then
                    local x_avg = math.floor(avg.x)
                    local y_avg = math.floor(avg.y)
                    local z_avg = math.floor(avg.z)
                    
                    log.info(string.format("MAG[%s][AVG]: X=%6d Y=%6d Z=%6d", 
                        get_chip_name(), x_avg, y_avg, z_avg))
                    
                    -- 上报XYZ平均值
                    report_mag_avg(x_avg, y_avg, z_avg)
                end
                sample_count = 0
            end
        else
            log.warn("MAG", "读取失败")
        end
        sys.wait(100)  -- 100ms间隔，每秒10次采样
    end
end)