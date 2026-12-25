PROJECT = "AUDIO_PA_TEST"
VERSION = "001.000.001"

log.info("main", PROJECT, VERSION)

-- sys库是标配
_G.sys = require("sys")
_G.sysplus = require("sysplus")

exaudio = require "exaudio"

-- 初始化音频硬件
exaudio.setup({
    model = "es8311",   -- 也可能是 "es8211"
    i2c_id = 1,         -- 你的I2C号
    pa_ctrl = 17,      -- 功放管脚
    dac_ctrl = 16       -- 编解码芯片电源管脚
})

app = require "app"

app.audio_play("欢迎使用智慧胸牌")

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!
