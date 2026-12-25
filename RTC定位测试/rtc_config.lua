--[[
@module  rtc_config
@summary RTC定位系统配置文件
@version 1.0
@date    2026.08.05
@author  用户
@usage
本文件为RTC定位系统的配置文件，包含：
1. NTRIP服务器配置（千寻位置）
2. UART串口配置（与RT-625N通信）
3. 系统运行参数
]]

local config = {}

-- NTRIP服务器配置（中国移动CORS）
config.ntrip = {
    server_addr = "140.143.212.42",       -- 中国移动CORS服务器IP
    server_port = 8002,                    -- 端口：8001(ITRF2014) 8002(WGS84) 8003(CGCS2000)
    mount_point = "RTCM32_GRECJ2",         -- 挂载点：RTCM32_GRECJ2(5星16频) RTCM32_GREC(4星11频) RTCM32_GRC4(3星8频)
    user_name   = "hzf85094",              -- 账号
    password    = "Abc73339",              -- 密码
    ggga_interval = 10000,                 -- GPGGA上报间隔（毫秒），10秒
    connect_timeout = 30000,               -- 连接超时（毫秒）
    reconnect_interval = 5000,             -- 重连间隔（毫秒），定位有效但连接断开时使用
}

-- UART串口配置（连接RT-625N卫星定位模块）
config.uart = {
    id = 1,                                -- 串口号，根据实际接线修改
    baudrate = 115200,                     -- 波特率
    databits = 8,                          -- 数据位
    stopbits = 1,                          -- 停止位
    parity = nil,                          -- 校验位
}

-- LBS基站定位配置（合宙免费lbsLoc2单基站定位）
config.lbs = {
    interval = 60000,                      -- LBS定位请求间隔（毫秒），60秒
}

-- MQTT上报配置
config.mqtt = {
    host = "116.62.161.117",               -- MQTT服务器地址
    port = 1883,                            -- MQTT服务器端口
    issl = false,                           -- 是否使用SSL加密
    user_name = "9linked",                  -- MQTT用户名
    password = "9linked!@Ksp",              -- MQTT密码
    pub_topic = "SafetyHelmet",             -- 发布主题
    report_interval = 10000,                -- 上报间隔（毫秒），10秒
}

-- 系统运行参数
config.system = {
    led_gpio = 21,                         -- 状态指示LED GPIO号
    led_blink_interval = 500,              -- LED闪烁间隔（毫秒）
}

return config
