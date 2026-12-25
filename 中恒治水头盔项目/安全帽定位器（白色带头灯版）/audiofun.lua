module(..., package.seeall)
local taskName = "task_audio"

local MSG_MD = "moreData"   -- 播放缓存有空余
local MSG_PD = "playDone"   -- 播放完成所有数据

-- es8311器件地址
local es8311_address = 0x18    -- 注意硬件差异，自己的实际地址
local record_cnt = 0
-- es8311初始化寄存器配置
local es8311_reg = {
	{0x45,0x00},
	{0x01,0x30},
	{0x02,0x10},
	{0x02,0x00},
	{0x03,0x10},
	{0x16,0x24},
	{0x04,0x20},
	{0x05,0x00},
	{0x06,3},
	{0x07,0x00},
	{0x08,0xFF},
	{0x09,0x0C},
	{0x0A,0x0C},
	{0x0B,0x00},
	{0x0C,0x00},
	{0x10,0x03},
	{0x11,0x7F},
	{0x00,0x80},
	{0x0D,0x01},
	{0x01,0x3F},
	{0x14,0x1a},
	{0x12,0x28},
	{0x13,0x00},
	{0x0E,0x02},
	{0x0F,0x44},
	{0x15,0x00},
	{0x1B,0x0A},
	{0x1C,0x6A},
	{0x37,0x48},
	{0x44,(0 <<7)},
	{0x17,210},    --MIC
	{0x32,200},     --喇叭
}

-- amr数据存放buffer，尽可能地给大一些
amr_buff = zbuff.create(20 * 1024)
--创建一个amr的encoder
encoder = codec.create(codec.AMR, false)

local record_res=false

audio_work_flg=false

local i2s_id = 0
local i2c_id = 0	
local record_cnt = 0
-- i2s数据接收buffer
local rx_buff = zbuff.create(3200)
-- i2s数据接收回调
local function record_cb(id, buff)
    if buff then
        log.info("I2S", id, "接收了", rx_buff:used())
        log.info("编码结果", codec.encode(encoder, rx_buff, amr_buff))		-- 对录音数据进行amr编码，成功的话这个接口会返回true, 默认编码等级为MR475
		record_cnt = record_cnt + 1
		if record_cnt >= 75 then	--超过5秒后停止
			log.info("I2S", "stop")
			--i2s.stop(i2s_id)
            recordStop()
            record_cnt=0
		end
    end
end

audio.on(0, function(id, event,buff)
    --使用play来播放文件时只有播放完成回调
    if event == audio.RECORD_DATA then -- 录音数据
        codec.encode(encoder, buff, amr_buff)
    elseif event == audio.RECORD_DONE then -- 录音完成
        sys.publish("AUDIO_RECORD_DONE")
    else
        local succ,stop,file_cnt = audio.getError(0)
        if not succ then
            if stop then
                log.info("用户停止播放")
            else
                log.info("第", file_cnt, "个文件解码失败")
            end
        end
        -- log.info("播放完成一个音频")
        sysplus.sendMsg(taskName, MSG_PD)
    end
end)

function record(t)
    sys.taskInit(function()
        local recordPath = "/record.amr"
        record_cnt = 0                                  --录音开始清除amr数据存放buffer数据，设置光标位置，设置录音时间归零，删除文件系统录音文件，打开mic和es8311电源
	    amr_buff:clear(0)
	    amr_buff:seek(0)
	    os.remove(recordPath)
	    --gpio.setup(26, 1)				
	    pm.power(pm.DAC_EN, true)	
        log.info("i2c initial",i2c.setup(0, i2c.FAST))		-- 开启i2c
        for i, v in pairs(es8311_reg) do					-- 初始化es8311
            i2c.send(0,es8311_address,v,1)
        end
        i2s.setup(0, 0, 8000, 16, 1, i2s.MODE_I2S)			-- 开启i2s
        i2s.on(0, record_cb) 								-- 注册i2s接收回调
        i2s.recv(0, rx_buff, 3200)
        i2c.send(0,es8311_address,{0x00, 0xc0},1)
        -- sys.wait(t*1000)
        -- sys.wait(1000)
        -- i2c.send(0, es8311_address,{0x00, 0x80},1)			-- ES8311停止录音
        -- log.info("record录音"..t.."秒结束")
        -- -- i2c.close(0)
        -- --gpio.setup(26, 0)									-- 录音完毕关闭mic和es8311电源，关闭i2c
        -- pm.power(pm.DAC_EN, false)	
        -- sys.publish("AUDIO_RECORD_DONE")
    end)
    return true
end

function recordStop()
    record_cnt=75
    log.info("停止录音")
    i2c.send(i2c_id, es8311_address, {0x00, 0x80}, 1)
    i2s.stop(i2s_id)
    --i2c.close(0)
    --gpio.setup(26, 0)			
    pm.power(pm.DAC_EN, false)
    sys.publish("AUDIO_RECORD_DONE")
end

function init8311()
    audio.config(0, 17, 1, 2, 1)
	pm.power(pm.DAC_EN, true)							-- 打开es8311芯片供电
	log.info("i2c initial", i2c.setup(i2c_id, i2c.FAST))		-- 开启i2c
	for i, v in pairs(es8311_reg) do -- 初始化es8311
		i2c.send(i2c_id, es8311_address, v, 1)
	end
		--i2s.setup(i2s_id, 0, 0, 0, 0, i2s.MODE_MSB)
	i2s.setup(i2c_id, 0, 44100, 16, 0, 0, 16)
end

-- 配置好audio外设
sys.taskInit(function()
    init8311()
    sys.publish("m_power", 1)
    sys.wait(3000)
    result = audio.play(0, "/luadb/start.amr")
    sys.wait(3000)
    result = audio.play(0, "/luadb/start.amr")
    log.info("播放开机语音结束",result)
    sys.wait(2000)
    result = audio.play(0, "/luadb/welcome.amr")
    sys.wait(2000)
    sys.publish("AUDIO_READY")
    sys.publish("m_power", 0)
end)

--录音上报
sys.subscribe("soundre", function(v)
    log.info("subscribe soundre","录音上报")
    if audio_work_flg then
        log.info("record", "正在工作中")
        return
    end
    audio_work_flg=true
    sys.taskInit(function()
        log.info("record", "开始录音")
        --计算总包数
        local totalPkg=math.ceil(v / 10)
        for i = 1, totalPkg do  
            encoder = codec.create(codec.AMR, false, 7)
            print("encoder", encoder)
            --record_res = audio.record(0, audio.AMR, 10, 7)
            record_res = record(10)
            sys.waitUntil("AUDIO_RECORD_DONE")
            audio_work_flg = false
            log.info("record", "录音结束", record_res)
            local mqttData = amr_buff:query()
            mqttfun.record_status = 2 -- 发送中
            protocols.pushRecordData(totalPkg..","..i..","..mqttData)
            amr_buff:clear(0) -- 清空缓冲区
            amr_buff:seek(0, 0)
            codec.release(encoder)
            encoder=nil
        end
        audio_work_flg = false
        mqttfun.record_status = 0
    end)
end)

--开始录音
sys.subscribe("start_record", function()
    if audio_work_flg then
        log.info("record", "正在工作中")
        return
    end
    audio_work_flg=true
    if mqttfun.record_status ~= 1 then
        sys.taskInit(function()
            sys.publish("mqtt_pub", system_cfg.mqtt_broker.voice_topic.."/cmd", "1")   ----"ShoulderLamp/voice/cmd"
            --sys.wait(2000)
            log.info("record", "开始录音")
            encoder = codec.create(codec.AMR, false, 7)
            print("encoder", encoder)
            --record_res = audio.record(0, audio.AMR, 10, 7)
            record_res = record(15)--录音，时长秒
            sys.waitUntil("AUDIO_RECORD_DONE")
            audio_work_flg=false
            log.info("record", "录音结束", record_res)
            local mqttData = amr_buff:query()
            mqttfun.record_status = 2 --发送中
            sys.publish("mqtt_pub", system_cfg.mqtt_broker.voice_topic, mqttData)   ----"ShoulderLamp/voice"
            amr_buff:clear(0)  -- 清空缓冲区
            amr_buff:seek(0,0)
            codec.release(encoder)
        end)
    else
        log.info("不可发送", record_status)
        return
    end
end)

sys.subscribe("AUDIO_RECORD_DONE", function()
    log.info("record", "AUDIO_RECORD_DONE 停止录音")
    audio_work_flg=false
end)

-- 停止录音
sys.subscribe("stop_record", function()
    log.info("record", "停止录音")
    --audio.recordStop(0) 
    recordStop()
end)

sys.subscribe("play_voice_data", function(data)
    if mqttfun.record_status == 2 then 
        log.debug("play_voice_data", "发送端，不播报")
        mqttfun.record_status = 0
        return
    end
    sys.taskInit(function()
        audio_work_flg=true
        log.debug("play_voice_data", "播放语音")
        local recordPath = "/record.amr"
        -- 保存数据到文件，然后播放
        os.remove(recordPath)
        io.writeFile(recordPath, "#!AMR\n")
        io.writeFile(recordPath, data, "a+b")

        result = audio.play(0, {recordPath})
        log.info("播放结束",result)
        audio_work_flg=false
        mqttfun.record_status = 0
    end)
end)

sys.subscribe("ptt_start", function()
    result = audio.play(0, "/luadb/pttstart.amr")
    log.info("播放对讲提示音结束",result)
end)

sys.subscribe("sos", function()
    -- 先开电源
    sys.publish("m_power", 1)

    -- 500ms 后初始化音频硬件
    sys.timerStart(function()
        init8311()
        log.info("初始化硬件成功")
        -- 延迟 200ms 确保初始化稳定（可调）
        sys.timerStart(function()
            -- 播放 start.amr
            audio.play(0, "/luadb/start.amr")
            -- 播放完 start 再播 sos.amr
            log.info("播放完成", "start.amr")

            sys.timerStart(function()
                audio.play(0, "/luadb/sos.amr")
                log.info("播放完成", "sos.amr")
                sys.publish("AUDIO_READY")

                -- 全部播放完后延迟 500ms 关电源
                sys.timerStart(function()
                    sys.publish("m_power", 0)
                end, 3000)
            end,2000)
        end, 200)
    end, 500)
end)



--录音播放测试
sys.subscribe("recordplay", function()
    sys.taskInit(function()
        local recordPath = "/record.amr"
        record_cnt = 0                                  --录音开始清除amr数据存放buffer数据，设置光标位置，设置录音时间归零，删除文件系统录音文件，打开mic和es8311电源
	    amr_buff:clear(0)
	    amr_buff:seek(0)
	    os.remove(recordPath)
	    --gpio.setup(26, 1)				
	    pm.power(pm.DAC_EN, true)	
        log.info("i2c initial",i2c.setup(0, i2c.FAST))		-- 开启i2c
        for i, v in pairs(es8311_reg) do					-- 初始化es8311
            i2c.send(0,es8311_address,v,1)
        end
        i2s.setup(0, 0, 8000, 16, 1, i2s.MODE_I2S)			-- 开启i2s
        i2s.on(0, record_cb) 								-- 注册i2s接收回调
        i2s.recv(0, rx_buff, 3200)
        i2c.send(0,es8311_address,{0x00, 0xc0},1)
        sys.wait(6000)
        i2c.send(0, es8311_address,{0x00, 0x80},1)			-- ES8311停止录音
        log.info("录音5秒结束")

        if rx_buff:len() then
            --写入文件
            io.writeFile(recordPath, "#!AMR\n")					-- 向文件写入amr文件标识数据
            io.writeFile(recordPath, amr_buff:query(), "a+b")	-- 向文件写入编码后的amr数据

            --播放录音
            i2s.setup(0, 0, 0, 0, 0, i2s.MODE_MSB)
            local result = audio.play(0, {recordPath})			-- 请求音频播放
            
            if result then
                sys.waitUntil("AUDIO_PLAY_DONE")	
                log.info("音频播放结果", result)			-- 等待音频播放完毕
            else
            end
        end
        -- i2c.close(0)
        --gpio.setup(26, 0)									--录音完毕关闭mic和es8311电源，关闭i2c
        pm.power(pm.DAC_EN, false)	
    end)
end)

local function audio_task()
    sys.waitUntil("AUDIO_READY")

    --下面为录音demo，根据适配情况选择性开启
    local recordPath = "/record.amr"
    result = audio.play(0, "/luadb/startrecode.mp3")
    log.info("record","开始录音")
    -- 录音
    --err = audio.record(0, audio.AMR, 5, 7, recordPath)
    err = record(5)
    sys.waitUntil("AUDIO_RECORD_DONE")
    log.info("record","录音结束",err)
    result = audio.play(0, {recordPath})
    while true do
        msg = sysplus.waitMsg(taskName, nil)
        if type(msg) == 'table' then
            if msg[1] == MSG_PD then
                log.info("录音播放结束")
                break
            end
        else
            log.error(type(msg), msg)
        end
    end

    -- -- 录音到内存自行编码
    -- encoder = codec.create(codec.AMR, false, 7)
    -- print("encoder",encoder)
    -- err = audio.record(0, audio.AMR, 5, 7)
    -- sys.waitUntil("AUDIO_RECORD_DONE")
    -- log.info("record","录音结束")
    -- os.remove(recordPath)
    -- io.writeFile(recordPath, "#!AMR\n")
	-- io.writeFile(recordPath, amr_buff:query(), "a+b")

	-- result = audio.play(0, {recordPath})
    -- while true do
    --     msg = sysplus.waitMsg(taskName, nil)
    --     if type(msg) == 'table' then
    --         if msg[1] == MSG_PD then
    --             log.info("播放结束")
    --             break
    --         end
    --     else
    --         log.error(type(msg), msg)
    --     end
    -- end

    -- amr 可播放采样率 8k/16k
    local amrs = {"/luadb/alipay.amr", "/luadb/2.amr", "/luadb/10.amr", "/luadb/yuan.amr"}
    -- 如需在同一个table内混播, 需要使用相同的采样率
    -- 此mp3为自由文件,无版权问题,合宙自录音频,若测试音质请使用其他高清mp3
    -- local mp3s = {"/luadb/test_32k.mp3"}
	-- ec618的固件需要用非full版本才能放下44k的MP3
    local mp3s = {"/luadb/welcome.amr"}	
    local counter = 0
    while true do
        log.info("开始播放")
        -- 两个列表前后播放
        if rtos.bsp() == "AIR105" then
            result = audio.play(0, "/luadb/test_32k.mp3")
        else
            result = audio.play(0, counter % 2 == 1 and amrs or mp3s)
        end
        counter = counter + 1
        if result then
        --等待音频通道的回调消息，或者切换歌曲的消息
            while true do
                msg = sysplus.waitMsg(taskName, nil)
                if type(msg) == 'table' then
                    if msg[1] == MSG_PD then
                        log.info("播放结束")
                        break
                    end
                else
                    log.error(type(msg), msg)
                end
            end
        else
            log.debug("解码失败!")
            sys.wait(1000)
        end
        if not audio.isEnd(0) then
            log.info("手动关闭")
            audio.playStop(0)
        end
		audio.pm(0,audio.SHUTDOWN)
		--低功耗测试打开下面的代码
		--[[
		audio.pm(0,audio.POWEROFF)	--低功耗可以选择SHUTDOWN或者POWEROFF，如果codec无法断电用SHUTDOWN
		pm.power(pm.USB, false)
		mobile.flymode(0, true)
		pm.request(pm.LIGHT)
		sys.wait(20000)
		mobile.flymode(0, false)
		]]
        log.info(rtos.meminfo("sys"))
        log.info(rtos.meminfo("lua"))
        sys.wait(1000)
    end
    sysplus.taskDel(taskName)
end

--sysplus.taskInitEx(audio_task, taskName, task_cb)

return{
    audio_work_flg=audio_work_flg
}
