-- USB虚拟串口模块
--[[
更新说明：


]]

local usb_uart_id 			= uart.VUART_0
local usb_uart_baud 		= 115200
local usb_uart_recv_buf 	= ""

----------------------------本地函数----------------------------

-- USB虚拟串口数据接收回调处理函数
local function usb_uart_recv_proc(id,len)
  local s = ""
  
  --读取数据
  repeat
    s = uart.read(id, len)
    if #s > 0 then              
      if not usb_uart_recv_buf then
        usb_uart_recv_buf = s
      else
        usb_uart_recv_buf = usb_uart_recv_buf..s
      end
    end
    --读取完指定长度的数据，退出循环
    if #s == len then break end
  until s == ""
  
  --帧格式检查  
	local sindex = string.find(usb_uart_recv_buf,"AT+",1,true)
	if sindex ~= 1 then
		usb_uart_recv_buf = ""
		return
	end
	
	local index = string.find(usb_uart_recv_buf,"#",1,true)
  if index then
    local sdata = string.sub(usb_uart_recv_buf,1,index)   -- 截取数据
    log.info("usb_uart_recv_proc",sdata)									-- 打印接收到的数据
    local result,checkdata = atset.cmd_proc(sdata)				-- 指令处理
    if result == "0" then                                 -- 结果回复
      if checkdata then 
        result = "OK"..","..checkdata
      else
        result = "OK"
      end
    else
      result = "ERROR"
    end
    uart.write(id,sdata.."\r\n"..result)									-- 处理结果回复：0 成功，1 失败	
    usb_uart_recv_buf=string.sub(usb_uart_recv_buf,index+1,-1)    -- 剩余数据截取，下一次继续处理
  end
end

----------------------------自动执行程序----------------------------

-- USB虚拟串口初始化
local result = uart.setup(usb_uart_id,usb_uart_baud,8,1)

-- 收取数据会触发回调, 这里的"receive" 是固定值
uart.on(usb_uart_id, "receive", usb_uart_recv_proc)









