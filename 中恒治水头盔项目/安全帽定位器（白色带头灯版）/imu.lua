local mpu6xxx = require "mpu6xxx"
-- local bmx = require "bmx"

i2cid = 0
i2c_speed = i2c.FAST

-- -- 定义阈值  
local ACCEL_THRESHOLD = 1.5  -- 加速度阈值 (g)  
local GYRO_THRESHOLD = 30     -- 陀螺仪阈值 (度/秒)  
local GRAVITY = 9.81         -- 重力加速度 (m/s^2)  

-- 检测跌倒的函数  
local function isFalling(accel, gyro)  
    -- 计算合成加速度  
    local acceleration = math.sqrt(accel.x^2 + accel.y^2 + accel.z^2)  
    log.info("合成加速度",acceleration)  
    -- 先检查加速度：如果合成加速度低于阈值  
    if acceleration >2000 then  
        log.info("合成加速度低于阈值，可能跌倒。")  

        -- 接下来检查陀螺仪是否有明显旋转  
        if math.abs(gyro.x) < 0 or  
           math.abs(gyro.y) < 0 or  
           math.abs(gyro.z) < 0 then  
            log.info("陀螺仪检测到旋转，判定为未跌倒。")  
            return false  -- 加速度低于阈值但是陀螺仪有较大旋转，认为未跌倒  
        end  
        
        -- 如果加速度低于阈值，且陀螺仪没有明显旋转，判定跌倒  
        return true  
    end  

    -- 加速度高于阈值，认为未跌倒  
    return false  
end  

-- 停止录音
sys.subscribe("AUDIO_RECORD_DONE", function()
    sys.taskInit(function() 
        log.info("stop_record", "停止录音,重新初始化陀螺仪")
        i2c.setup(i2cid,i2c_speed)
        mpu6xxx.init(i2cid)--初始化,传入i2c_id
    end)
end)

sys.subscribe("instimepush", function()
    
end)

sys.taskInit(function()
    sys.wait(3000)
    i2c.setup(i2cid,i2c_speed)
    sys.wait(500)
    mpu6xxx.init(i2cid)
    sys.wait(1000)
    -- bmx.init(i2cid)--初始化,传入i2c_id

    while 1 do
        sys.wait(system_cfg.pushTime.instime*100)
        sys.publish("m_power",1)
        sys.wait(100)
        if audiofun.audio_work_flg then
            sys.wait(10000)
            return
        end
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
        -- 六轴传感器数据
        local temp = mpu6xxx.get_temp()--获取温度
        log.info("6050temp", temp)
        local accel = mpu6xxx.get_accel()--获取加速度

        log.info("6050accel", "accel.x",accel.x,"accel.y",accel.y,"accel.z",accel.z)
        local gyro = mpu6xxx.get_gyro()--获取陀螺仪

        log.info("6050gyro", "gyro.x",gyro.x,"gyro.y",gyro.y,"gyro.z",gyro.z)
        -- 数据上传
        protocols.pushGyroscope(accel.x..","..accel.y..","..accel.z,gyro.x..","..gyro.y..","..gyro.z,"")
        -- 检测跌倒  
        if isFalling(accel, gyro) then
            print("检测到跌倒！")  
            protocols.pushFallAlarm()
        end
        sys.publish("m_power",0)
        -- sys.wait(100)
        -- local temp = mpu6xxx.get_temp()--获取温度
        -- log.info("6050temp", temp)
        -- local accel = mpu6xxx.get_accel()--获取加速度
        -- log.info("6050accel", "accel.x",accel.x,"accel.y",accel.y,"accel.z",accel.z)
        -- local gyro = mpu6xxx.get_gyro()--获取陀螺仪
        -- log.info("6050gyro", "gyro.x",gyro.x,"gyro.y",gyro.y,"gyro.z",gyro.z)
    end
end)