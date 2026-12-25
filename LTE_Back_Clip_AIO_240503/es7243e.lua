-- ES7243E功能模块
--[[
更新说明：
2023.12.18
1、0x0D寄存器的值改为0x80，输出R+R数据；

]]

-- es7243e器件地址
local es7243e_address = 0x10

-- es7243e初始化寄存器配置
local es7243e_reg = {
  {0x01, 0x3A},
	{0x00, 0x80},
	{0xF9, 0x00},
	{0x04, 0x02},
	{0x04, 0x01},
	{0xF9, 0x01},
	{0x00, 0x1E},
	{0x01, 0x00},
	--radio 256
	{0x03, 0x20},		-- 128倍过采样率
	{0x04, 0x01},		-- MULT_PRE=2倍
	{0x0D, 0x80},		-- 00 输出L+R，80 输出R+R 
	{0x05, 0x00},		-- 时钟设置
	{0x06, 4 - 1},		-- BCLK分频系数：4
	{0x07, 0x00},		-- LRCK分频系数高3位
	{0x08, 0xFF},		-- LRCK分频系数低8位：256
	
	{0x02, (0x00 << 7) + 0},	--时钟源选择，默认值
	{0x09, 0xCA},		-- S1 TIMER：
	{0x0A, 0x85},		-- S3 TIMER：
	{0x0B, 0xC0 + 0x00 + (0x03 << 2)},	-- SDP模式控制：SDP OUT L/R MUTE，16位
	{0x0E, 191},		-- ADC VOLUME：0dB,0.5dB/LSB
	{0x10, 0x38},		-- ADC噪声门限：-78dB，噪声检测时间：30ms
	{0x11, 0x16},		-- ADC auto mute out gain select：-4dB
	{0x14, 0x0C},		-- 默认值
	{0x15, 0x0C},		-- 默认值
	{0x17, 0x02},		-- normal vmid operation
	{0x18, 0x26},		-- ADC bias setting level2，
	{0x0F, 0x80},		-- dynamic HPF，ADC automute dis
	{0x19, 0x77},		-- PGA BIAS SET
	{0x1F, 0x08},		-- disable internal reference voltage
	{0x1A, 0xF4},		-- ADCIxBIAS
	{0x1B, 0x66},		-- ADCSMBIAS_SW/ADCCMBIAS_SW
	{0x1C, 0x44},		-- ADCVRPBIAS/ADCCPPBIAS_SW
	{0x1E, 0x00},		-- LP_PGA disable
	{0x20, 0x10 + 14},	-- select MIC1 as PGA1 input,PGA GAIN=37.5dB
	{0x21, 0x10 + 14},	-- select MIC2 as PGA2 input,PGA GAIN=37.5dB
	{0x00, 0x80 + (0 << 6)},	-- 
	{0x01, 0x3A},		-- 
	{0x16, 0x3F},		-- 使能模拟电路，ADC BIAS，复位调制器1/2，关闭ADC和PGA
	{0x16, 0x00},		-- 使能所有模拟电路
	{0x0B, (0x03 << 2)},-- 取消静音，16位字宽，I2S模式
	{0x00, (0x80) + (1 << 6)},	--CSM power up,Master模式
}

---------------------------本地函数-------------------------
-- i2s数据接收buffer：3200字节
local rx_buff = zbuff.create(3200)

-- amr数据存放buffer：30K字节
local amr_buff = zbuff.create(1024*30)

--创建一个amr的encoder
local encoder = codec.create(codec.AMR, false)

-- i2s数据接收回调函数
local function record_cb(id, buff)
    if buff then
        log.info("I2S", id, "接收了", rx_buff:used())			 -- 打印接收到的数据长度
        codec.encode(encoder, rx_buff, amr_buff)           -- 对录音数据进行amr编码，默认MR475编码，成功返回true
    end
end

---------------------------调用后自动执行程序-------------------------
-- 注册录音控制任务
sys.taskInit(function()
    while 1 do
      if not Record_enable then                     --等待录音使能
        sys.wait(10)	
      else
        local result
        Record_enable = false                       --每条命令，只执行一次录音
        log.info("record_task Start")  
        i2c.setup(0, i2c.SLOW)										  -- 开启i2c
        i2s.setup(0, 0, 8000, 16, 1, i2s.MODE_I2S)  -- 开启i2s：右声道
        i2s.on(0, record_cb)                        -- 注册i2s接收回调
        i2s.recv(0, rx_buff, 3200)									-- 开始接收i2s数据
        sys.wait(300)                               -- 等待初始化完成
        for i, v in pairs(es7243e_reg) do           -- 初始化es7243e
          result=i2c.send(0,es7243e_address,v,1)
          sys.wait(1)
          if not result then
            log.info("i2c.send Error",i)
          end
        end
        sys.wait(Record_time*1000)									-- 延迟等待录音完成
        i2c.send(0, es7243e_address,{0x00, (0x80) + (0 << 6)},1)    -- 停止录音
        i2s.stop(0)                                                 -- 停止接收
      
        log.info("record_task Finish")
        local code_len = amr_buff:used()            -- 计算接收数据长度
        local frame_num_int = math.floor(code_len/512)
        local frame_num_total
        if code_len % 512 ~= 0 then
          frame_num_total = tostring(frame_num_int+1)   --数据转换为string格式
        else
          frame_num_total = tostring(frame_num_int)
        end

        -- 数据格式：<总帧数>,<当前帧序号>,<帧数据>
        for i=1,frame_num_int do
          mysocket.Socket_insert_msg(Frame_code_RECORD,frame_num_total..","..tostring(i)..","..string.toHex(amr_buff:query(512*(i-1),512)))
          sys.wait(100)
        end
        if code_len % 512 ~= 0 then
          mysocket.Socket_insert_msg(Frame_code_RECORD,frame_num_total..","..frame_num_total..","..string.toHex(amr_buff:query(512*frame_num_int,code_len%512)))
        end
        amr_buff:del()                            -- 删除已用内存
      end
    end
end)





