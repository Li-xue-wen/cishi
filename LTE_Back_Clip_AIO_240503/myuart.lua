-- 串口功能模块
-- 如果传输二进制/十六进制数据, 部分字符不可见, 不代表没收到
-- 关于收发hex值,请查阅 https://doc.openluat.com/article/583
--[[
【MCUtoLTE交互指令】
RUNMD：1 激活，2 开机，3 关机，4 心跳，5 GPS，6 SOS
SETRT：指令处理结果回复，0 成功，1 失败
BATCP：电池容量上报，0~100

【更新说明】
-------------------------------
23.12.19
1、POWEROFF模式为第一优先级，该模式下仅处理关机请求；
-------------------------------
24.03.31
1、uart_recv_proc函数中接收结束依据改为*；
-------------------------------
24.04.03
1、修改RUNMD命令的解析程序；
2、完善BATCP命令解析流程；
-------------------------------
24.04.04
1、串口波特率改为4800；
]]

local uartid 	        = 1
local baud 		        = 4800
local uart_recv_buf   = ""

----------------------------本地函数----------------------------

-- 串口接收数据帧处理
-- 返回值：0 成功，1 失败，F 设置结果返回指令（无需二次回复）
local function mcu_cmd_proc(data)
	-- 帧格式判断
	local sindex=string.find(data,"&",1,true)
	if not sindex then 
		return "1"
	end
	
	local eindex=string.find(data,"=",1,true)
	if not eindex or eindex-sindex~=6 then 
		return  "1"
	end
	
	-- 数据部分截取
	local sdata=string.sub(data,eindex+1,-2)
	if not sdata then 
		return  "1" 
	end
	
	-- 指令部分截取
	local cmd=string.sub(data,sindex+1,eindex-1)
	
	-- 打印接收数据
	log.info("myuart.mcu_cmd_proc",cmd,sdata)
	
	-- 运行模式设置指令：1 激活，2 开机，3 关机，4 心跳，5 GPS，6 SOS
	if cmd=="RUNMD" then              
		if sdata == "3" then				    -- 设备关机(第一优先级)
			Run_mode = "POWEROFF"
		elseif Run_mode ~= "POWEROFF" then
			if sdata == "1" then			    -- 设备首次激活上报
				Run_mode = "ACTI"
			elseif sdata == "2" then		  -- 设备开机
				Run_mode = "POWERON"
			elseif sdata == "4" then		  -- 心跳
				Run_mode = "HEART"
			elseif sdata == "5" then		  -- GPS
				Run_mode = "GPS" 
			elseif sdata == "6" then		  -- SOS
				Run_mode = "SOS"
				SOS_Reply_OK = 0
			else 
				return "1" 	
			end
		end
		
  -- 电池容量上报指令：0~100
	elseif  cmd=="BATCP" then         
		Bat_capacity = tonumber(sdata)
		if not Bat_capacity or Bat_capacity>100 then return "1" end
		log.info("Bat_capacity Update",Bat_capacity)
		
	--指令处理结果上报：无需二次回复
	elseif  cmd=="SETRT" then         
		return "F"
		
	--无效指令：回复错误
	else                              
		return "1" 
	end

	return "0" 
end

-- 串口数据接收回调处理函数
-- id：触发回调的串口编号，len：接收到的数据长度
local function uart_recv_proc(id,len)
  -- 数据接收
  local s = ""
  repeat
    s = uart.read(id, len)
    if #s > 0 then              
      if not uart_recv_buf then
        uart_recv_buf = s
      else
        uart_recv_buf = uart_recv_buf..s
      end
    end
    if #s == len then break end
  until s == ""
	
	-- 数据处理
	while uart_recv_buf ~= "" do
		local sindex = string.find(uart_recv_buf,"&",1,true)
		if sindex ~= 1 then
			uart_recv_buf = string.sub(uart_recv_buf,2,-1)          -- 首字符不是帧头，丢弃
		else
			local index = string.find(uart_recv_buf,"*",1,true)     -- 帧尾查询
			if index then
				log.info("uart_recv_proc",uart_recv_buf)							-- 打印接收到的数据
				local result = mcu_cmd_proc(string.sub(uart_recv_buf,1,index))		-- 接收数据处理
				if result ~= "F" then
					uart.write(id,"&SETRT="..result.."*")							  -- 处理结果回复：0 成功，1 失败，F 不回复
				end
				uart_recv_buf=string.sub(uart_recv_buf,index+1,-1)		-- 剩余数据截取
			else
				uart_recv_buf = ""
			end
		end
	end
end

----------------------------自动执行程序----------------------------

--串口初始化
local result = uart.setup(uartid,baud,8,1)

--开启串口并注册串口接收回调处理函数，注意"receive"为固定值
uart.on(uartid, "receive", uart_recv_proc)








