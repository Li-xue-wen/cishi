PROJECT = "air700ech"
VERSION = "001.000.002"

log.info("main", PROJECT, VERSION)

_G.sys = require("sys")
_G.sysplus = require("sysplus")

require("system_cfg")
require("protocols")
require("fota")
require("gnss")
require("flashled")
require("mqttfun")

if wdt then
    -- 添加硬狗防止程序卡死，在支持的设备上启用这个功能
    wdt.init(9000)
    sys.timerLoopStart(wdt.feed, 3000)
end

-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!
