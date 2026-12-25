-- Socket管理功能模块
--[[
程序逻辑：
1、通过socket_ctrl函数管理数据收发：
（1）通过uplink消息发送数据；
（2）通过downlink消息接收数据；
2、通过socket_task函数管理连接；
3、通过mysocket.Socket_insert_msg函数发送数据；
4、通过netset.Cmd_Proc函数处理远程指令；

更新说明：
------------------------------
23.12.14
1、上报时间间隔为0时，不上报数据；
------------------------------
23.12.15
1、开关机模式下需上报一次定位数据，故状态数据发送后，不用马上关机；
------------------------------
23.12.23
1、增加备用服务器切换功能：主服务器超时未连接，自动切换至备用服务器，若备用服务器依旧无法连接，直接关机；
------------------------------
24.04.04
1、增加备用服务器启闭功能，方便快速屏蔽相应功能；
]]

mysocket = {}

local netset = require "netset"
local taskName = "sc"
local topic = taskName .. "_txrx"
local Is_Back_Server_Used = false       -- 当前连接的服务器参数：true 备用服务器，false 主服务器

-------------------------------本地函数-----------------------------------
-- 处理未识别的网络消息
local function netCB(msg)
	log.info("未识别的网络消息", msg[1], msg[2], msg[3], msg[4])
end

-- 网络连接管理函数
local function socket_task(d1Name, txqueue, rxtopic)
  local host_now 
  local port_now
  local rx_buff = zbuff.create(1024)          --申请接收缓冲区
  local netc = socket.create(nil, d1Name)     --创建socket ctrl句柄

  -- 确认连接类型：TCP or UDP
  local is_udp = false
  if Server_type=="UDP" then
    is_udp=true
  end
  socket.config(netc, nil, is_udp, false)     --配置网络信息

  -- 连接管理
  while true do
    -- 确认准备连接的服务器信息
    if Is_Back_Server_Used then
        host_now = Backup_Server_host
        port_now = Backup_Server_port
    else
        host_now = Server_host
        port_now = Server_port
    end
    log.info("socket", host_now, port_now, Server_type)

    -- 连接服务器：15秒超时
    log.info("mysocket", "开始连接服务器")
    local result = libnet.connect(d1Name, 15000, netc, host_now, port_now)
    if result then
      log.info("mysocket", "服务器已连接")
      Link_state = true
      uart.write(1,"&NETST=1*")	
    else
      log.info("mysocket", "服务器连接失败")
      Link_state = false
      uart.write(1,"&NETST=0*")	
    end

    -- 连接成功处理
    while result do
      -- 循环接收数据
      local succ, param = socket.rx(netc, rx_buff)
      if not succ then
        log.info("服务器断开了", succ, param, host_now, port_now)
        Link_state = false
        uart.write(1,"&NETST=0*")	
        break
      end

      -- 服务器下发数据处理
      if rx_buff:used() > 0 then
        log.info("mysocket", "收到服务器数据，长度", rx_buff:used())
        local data = rx_buff:query()                --取出数据
        sys.publish(rxtopic, "downlink", data)      --发布数据接收消息
        rx_buff:del()                               --清空缓存
      end

      -- 等待网络事件，30s超时时间，例如: 服务器下发数据, 有数据准备上报, 服务器断开连接
      result, param, param2 = libnet.wait(d1Name, 30000, netc)
--      log.info("libnet", "wait", result, param, param2)

      -- 超时无事件发生，连接可能已断开
      if not result then              
        log.info("mysocket", "服务器断开了", result, param)
        Link_state = false
        uart.write(1,"&NETST=0*")	
        break
        
      -- 发送数据处理
      elseif #txqueue > 0 then        
        while #txqueue > 0 do
          local data = table.remove(txqueue, 1)
          if not data then break end
          result,param = libnet.tx(d1Name, 15000, netc,data)
--          log.info("libnet", "发送数据的结果", result, param)
          if not result then
            log.info("socket", "数据发送异常", result, param)
            break
          end
        end
      end
    end

    -- 网络连接失败，关闭连接
    libnet.close(d1Name, 5000, netc)  
        
    -- 备用服务器禁用，延迟1s后进入待机状态
    if not Backup_Server_Enable then
      atset.shut_down("2",1000)
      sys.wait(10*1000)
          
    -- 备用服务器启用，如果是备用服务器依旧无法连接，延迟1s后进入待机状态
    else
      if Is_Back_Server_Used and host_now == Backup_Server_host and port_now == Backup_Server_port then
        atset.shut_down("2",1000)
        sys.wait(10*1000)            
      end        
    end
    
    -- 延迟10s，等待重连
    sys.wait(10*1000)                           
  end
end

-- 网络数据收发控制函数
local function socket_ctrl()
  local txqueue = {}
  sysplus.taskInitEx(socket_task, taskName, netCB, taskName, txqueue, topic)
  while true do
    local result, tp, data = sys.waitUntil(topic, 30000)
    if tp == "uplink" then              -- 上行数据处理
      table.insert(txqueue, data)
      sys_send(taskName, socket.EVENT, 0)
    elseif tp == "downlink" then        -- 下行数据处理
      netset.Cmd_Proc(data)    
    end
  end
end

-- CRC32值计算
-- 输入：待校验的字符串
-- 输出：字符串形式的8位16进制校验值
local function crc32_string(originstr)
  local crcvalue = string.format("%08x",crypto.crc32(originstr))  -- CRC32值计算
  local crcstring = string.format("%s",crcvalue)                  -- 转成字符串形式
  return string.upper(crcstring)                                  -- 统一转换为大写
end

-- 网络连接状态延迟判断回调函数
-- 若60s内未连接服务器，启用备用服务器
-- 仅备用服务器开启的情况下有效
local function Net_Connect_Delay_Callback()
  if not Link_state  and Backup_Server_Enable then
    Is_Back_Server_Used = true
  end
end

-- 关机请求确认回复延迟判断回调函数
-- 32s内无回复，调用该函数，恢复待机模式
local function Device_Poweroff_Fail_Callback()
    atset.shut_down("2",1000)       -- 延迟1s后进入待机状态
end

-- FOTA结果查询回调函数
local function FOTA_Result_Check_Callback()
    if FOTA_Result then
        atset.shut_down("2")        -- FOTA更新结束后回复MCU进入待机状态
        sys.timerStopAll(FOTA_Result_Check_Callback)
    end
end

-------------------------------全局函数-----------------------------------

-- 数据上报函数
-- framecode：功能码，详见config文件
-- data：待上报的数据，string格式
-- 默认帧格式：<Frame_head>,<Device_Type>,<IMEI>,<Frame_code>,<Data>,<CRC32><Frame_end>
function mysocket.Socket_insert_msg(framecode,data)
    -- 数据组帧
    local sdata=Frame_head..","..Device_Type..","..Device_imei..","..framecode..","..data..","
    local crc_string = crc32_string(sdata)
    sdata=sdata..crc_string..Frame_end

    -- 数据发布
    sys.publish(topic, "uplink", sdata)
end

-------------------------------自动执行程序-----------------------------------

-- 注册Socket控制任务
sys.taskInit(socket_ctrl)

-- 注册心跳包上报函数：上报时间间隔Report_time_heart
-- 仅HEART/GPS/SOS/SET/REMOTE模式下上报心跳包
sys.taskInit(function()
  while 1 do
    if Link_state and (Run_mode=="HEART" or Run_mode=="SOS" or Run_mode=="SET" or Run_mode=="GPS" or Run_mode=="REMOTE") then
      if Report_time_heart==0 and Run_mode=="HEART" then  --上报时间间隔为0，且不上报心跳数据
        atset.shut_down("2",1000)
        sys.wait(1000)
      else
        local rssi=nil
        while not rssi do 
          rssi = tostring(mobile.csq())     -- RSSI值读取
        end
        while Bat_capacity==0 do            -- 电池容量记录
          sys.wait(10)
        end
      
        -- 数据组帧上报
        local sdata = rssi..","..GNSS_state..","..tostring(Bat_capacity)    -- <信号RSSI>,<GPS定位状态>,<电池容量>
        rssi=nil
        mysocket.Socket_insert_msg(Frame_code_HEART,sdata)	                
      
        -- 心跳模式下，上报一次数据后，等待更新固件，完成后直接关机
        if Run_mode=="HEART" then               
          if FOTA_Result then
            atset.shut_down("2",1000)
          else
            sys.timerLoopStart(FOTA_Result_Check_Callback,100)
          end
        end
        sys.wait(Report_time_heart*1000)
      end
    else
        sys.wait(10)
    end
  end
end)

-- 注册SOS数据上报任务：固定时间间隔5s
sys.taskInit(function()
  while 1 do
    if Run_mode=="SOS" and Link_state and SOS_Reply_OK==0 then
      mysocket.Socket_insert_msg(Frame_code_SOS,"SOS")
      sys.wait(5000)      -- 收到确认回复前，每隔5s上报一次SOS数据
    else
      sys.wait(10)
    end
  end
end)

-- 注册设备状态上报任务
sys.taskInit(function()
	local Run_mode_temp         --历史工作模式缓存
  while 1 do
    if Link_state and Run_mode~=Run_mode_temp then
      Run_mode_temp = Run_mode
      if Run_mode=="ACTI" then
        mysocket.Socket_insert_msg(Frame_code_Activate,"1")	            -- 激活上报：数据上报完成直接关机
        atset.shut_down("2",1000)
      elseif Run_mode=="POWERON" then
        mysocket.Socket_insert_msg(Frame_code_Poweron,"1")	            -- 开机上报：数据上报完成，等待上报一次GPS/LBS数据
      elseif Run_mode=="POWEROFF" then
        mysocket.Socket_insert_msg(Frame_code_Poweroff,"1")	            -- 关机上报：数据上报完成，等待服务器回复（等待时间32s）
        sys.timerStart(Device_Poweroff_Fail_Callback,32*1000)
      end
    else
      sys.wait(10)
    end
  end
end)

-- 网络连接状态延迟判断：60s延迟时间
sys.timerStart(Net_Connect_Delay_Callback, 60*1000)

return mysocket









