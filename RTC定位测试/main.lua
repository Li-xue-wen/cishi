--[[
@module  main
@summary RTC定位测试 - 主程序入口
@version 1.0
@date    2026.08.05
@author  用户
@usage
本demo演示的核心功能为：
使用AIR8000模组开发板，通过NTRIP协议连接千寻位置RTC服务器，
将RT-625N卫星定位模块的单点坐标(GPGGA)上传到服务器，
接收服务器下发的RTCM差分数据并转发给RT-625N进行RTK高精度定位。

数据流：
① RT-625N → UART → AIR8000：GPGGA单点定位坐标
② AIR8000 → NTRIP → 千寻服务器：上传GPGGA坐标
③ 千寻服务器 → NTRIP → AIR8000：返回RTCM差分数据
④ AIR8000 → UART → RT-625N：转发RTCM数据进行RTK解算

硬件连接：
- Air8000 UART1(TX/RX) ←→ RT-625N UART(TX/RX)
- Air8000 GND ←→ RT-625N GND
- Air8000 4G天线（用于联网）
]]


--[[
必须定义PROJECT和VERSION变量，Luatools工具会用到这两个变量，远程升级功能也会用到这两个变量
PROJECT：项目名，ascii string类型
        可以随便定义，只要不使用,就行
VERSION：项目版本号，ascii string类型
        如果使用合宙iot.openluat.com进行远程升级，必须按照"XXX.YYY.ZZZ"三段格式定义：
            X、Y、Z各表示1位数字，三个X表示的数字可以相同，也可以不同，同理三个Y和三个Z表示的数字也是可以相同，可以不同
            因为历史原因，YYY这三位数字必须存在，但是没有任何用处，可以一直写为999
        如果不使用合宙iot.openluat.com进行远程升级，根据自己项目的需求，自定义格式即可
]]
PROJECT = "rtc_positioning"
VERSION = "001.999.000"


-- 引入必要的库文件(lua编写), 内部库不需要require
sys = require("sys")

-- 在日志中打印项目名和项目版本号
log.info("main", PROJECT, VERSION)


-- 如果内核固件支持errDump功能，此处进行配置，【强烈建议打开此处的注释】
-- 因为此功能模块可以记录并且上传脚本在运行过程中出现的语法错误或者其他自定义的错误信息，可以初步分析一些设备运行异常的问题
-- 以下代码是最基本的用法，更复杂的用法可以详细阅读API说明文档
-- 启动errDump日志存储并且上传功能，600秒上传一次
-- if errDump then
--     errDump.config(true, 600)
-- end


-- 使用LuatOS开发的任何一个项目，都强烈建议使用远程升级FOTA功能
-- 可以使用合宙的iot.openluat.com平台进行远程升级
-- 也可以使用客户自己搭建的平台进行远程升级
-- 远程升级的详细用法，可以参考fota的demo进行使用


-- 加载RTC定位主应用模块
rtc_app = require("rtc_app")

-- 启动RTC定位应用
rtc_app.start()


-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后不要加任何语句!!!!!因为添加的任何语句都不会被执行
