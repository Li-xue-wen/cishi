--[[
@module  led_blink_app
@summary QMC5883P/QMC5883L/HMC5883L 磁力计测试
@version 1.0
@date    2025.11.21
@author  LuatOS
@usage
本demo演示的核心功能为：
1、自动检测芯片类型(QMC5883L/QMC5883P/HMC5883L)
2、自动校准磁力计
3、读取三轴磁力计数据并计算方位角
]]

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

-- 校准参数
local g_calibration = {
    x_offset = 0,
    y_offset = 0,
    z_offset = 0,
    x_scale = 1.0,
    y_scale = 1.0,
    z_scale = 1.0,
    calibrated = false
}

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

-- 根据方位角获取方向字符串
local function get_direction(angle)
    local directions = {
        {0,   "北"},
        {22.5, "北东北"},
        {45,  "东北"},
        {67.5, "东东北"},
        {90,  "东"},
        {112.5, "东东南"},
        {135, "东南"},
        {157.5, "南东南"},
        {180, "南"},
        {202.5, "南西南"},
        {225, "西南"},
        {247.5, "西西南"},
        {270, "西"},
        {292.5, "西西北"},
        {315, "西北"},
        {337.5, "北西北"},
        {360, "北"},
    }
    
    for i = 1, #directions - 1 do
        if angle >= directions[i][1] and angle < directions[i+1][1] then
            return directions[i][2]
        end
    end
    return "北"
end

-- 计算方位角（基于X和Y轴）
local function calculate_bearing(raw)
    if not raw or raw.x == 0 and raw.y == 0 then
        return 0
    end
    
    local bearing = math.atan2(raw.y, raw.x) * 180 / math.pi
    
    bearing = 90 - bearing
    
    if bearing < 0 then
        bearing = bearing + 360
    end
    if bearing >= 360 then
        bearing = bearing - 360
    end
    
    return bearing
end

-- 收集校准数据
local function collect_calibration_data(sample_count)
    log.info("CAL", "正在收集校准数据，请缓慢旋转传感器...")
    
    local min_x, max_x = 32767, -32768
    local min_y, max_y = 32767, -32768
    local min_z, max_z = 32767, -32768
    
    for i = 1, sample_count do
        local raw = read_raw()
        if raw then
            min_x = math.min(min_x, raw.x)
            max_x = math.max(max_x, raw.x)
            min_y = math.min(min_y, raw.y)
            max_y = math.max(max_y, raw.y)
            min_z = math.min(min_z, raw.z)
            max_z = math.max(max_z, raw.z)
        end
        sys.wait(50)
        
        if i % 20 == 0 then
            log.info("CAL", string.format("进度: %d/%d", i, sample_count))
        end
    end
    
    return {
        min_x = min_x, max_x = max_x,
        min_y = min_y, max_y = max_y,
        min_z = min_z, max_z = max_z
    }
end

-- 执行校准
local function calibrate()
    log.info("CAL", "=== 开始磁力计校准 ===")
    log.info("CAL", "请在接下来10秒内，将传感器缓慢旋转360度")
    log.info("CAL", "确保每个方向都能被采样到")
    
    sys.wait(2000)
    
    local data = collect_calibration_data(200)
    
    log.info("CAL", string.format("X: min=%d, max=%d", data.min_x, data.max_x))
    log.info("CAL", string.format("Y: min=%d, max=%d", data.min_y, data.max_y))
    log.info("CAL", string.format("Z: min=%d, max=%d", data.min_z, data.max_z))
    
    -- 计算偏移量（硬铁校正）
    g_calibration.x_offset = (data.max_x + data.min_x) / 2
    g_calibration.y_offset = (data.max_y + data.min_y) / 2
    g_calibration.z_offset = (data.max_z + data.min_z) / 2
    
    -- 计算量程
    local x_range = (data.max_x - data.min_x) / 2
    local y_range = (data.max_y - data.min_y) / 2
    local z_range = (data.max_z - data.min_z) / 2
    
    -- 计算缩放因子（软铁校正）
    local avg_range = (x_range + y_range + z_range) / 3
    g_calibration.x_scale = avg_range / x_range
    g_calibration.y_scale = avg_range / y_range
    g_calibration.z_scale = avg_range / z_range
    
    g_calibration.calibrated = true
    
    log.info("CAL", "=== 校准完成 ===")
    log.info("CAL", string.format("偏移量: X=%.0f, Y=%.0f, Z=%.0f", 
        g_calibration.x_offset, g_calibration.y_offset, g_calibration.z_offset))
    log.info("CAL", string.format("缩放因子: X=%.3f, Y=%.3f, Z=%.3f", 
        g_calibration.x_scale, g_calibration.y_scale, g_calibration.z_scale))
end

-- 应用校准到原始数据
local function apply_calibration(raw)
    if not g_calibration.calibrated or not raw then
        return raw
    end
    
    return {
        x = (raw.x - g_calibration.x_offset) * g_calibration.x_scale,
        y = (raw.y - g_calibration.y_offset) * g_calibration.y_scale,
        z = (raw.z - g_calibration.z_offset) * g_calibration.z_scale
    }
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
    
    -- 执行校准
    calibrate()
    
    log.info("MAG", "开始读取数据...")
    
    -- 循环读取
    while true do
        local raw = read_raw()
        if raw then
            -- 应用校准
            local calibrated = apply_calibration(raw)
            local mag = math.sqrt(calibrated.x*calibrated.x + calibrated.y*calibrated.y + calibrated.z*calibrated.z)
            local bearing = calculate_bearing(calibrated)
            local direction = get_direction(bearing)
            log.info(string.format("MAG[%s]: X=%6d Y=%6d Z=%6d | M=%.2f | 方位角=%.1f° [%s] %s", 
                get_chip_name(), 
                math.floor(calibrated.x), math.floor(calibrated.y), math.floor(calibrated.z), 
                mag, bearing, direction,
                g_calibration.calibrated and "(已校准)" or "(未校准)"))
        else
            log.warn("MAG", "读取失败")
        end
        sys.wait(500)
    end
end)