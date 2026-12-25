--[[
更新说明：


]]

-- LuaTools需要PROJECT和VERSION这两个信息
-- 注意中间位无效
PROJECT = "Back_Clip_Positioning"
VERSION = "1.0.0"               

--（1）LOG等级选择
--LOG_LEVEL = log.LOG_SILENT
LOG_LEVEL = log.LOG_INFO

--（2）LOG等级设置
log.setLevel(LOG_LEVEL)

--（3）打印项目及版本信息
log.info("main", PROJECT, VERSION)

--（4）默认文件加载
sys = require("sys")
sysplus = require("sysplus")

--（5）加载配置文件
config = require "config"

--（6）加载IMEI查询模块
myimei = require "myimei"

--（7）加载AT指令模块
atset = require "atset"

--（8）加载SMS功能模块
mysms = require "mysms"

--（9）加载GPIO模块
mygpio = require "mygpio"

--加载电池电量采集模块
--batadc = require "batadc"

--（10）加载网络模块
libnet = require "libnet"

--（11）加载串口模块
myuart = require "myuart"

--（12）加载USB虚拟串口模块
myusb = require "myusb"

--（13）加载网络模块
mysocket = require "mysocket"

--（14）加载GPS和LBS模块
mygps = require "mygps"
mylbs = require "mylbs"

--（15）加载ES7243E模块
es7243e = require "es7243e" 

--（16）加载FOTA模块
myfota = require "myfota"   

sys.run()






