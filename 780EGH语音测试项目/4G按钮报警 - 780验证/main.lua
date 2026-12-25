PROJECT = "air780egh"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

_G.sys = require("sys")
_G.sysplus = require("sysplus")

app = require "app"
exaudio = require "exaudio"

app.audio_play("欢迎使用智慧定位头盔")

-- 每秒打印一次日志
local count = 0
sys.timerLoopStart(function()
    count = count + 1
    log.info("main", "运行中", count, "秒")
end, 1000)

sys.run()
