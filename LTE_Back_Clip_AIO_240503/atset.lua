-- AT指令设置功能模块
--[[
【支持的指令】
-- AT+RUNMODE=<0/1/2>#				  工作模式设置：0 进入IDLE模式，1 进入SET模式，2 进入REMOTE模式
-- AT+SERVERSET=<IP>,<PORT>#		服务器IP/PORT设置，其中IP可以是域名
-- AT+SERVERTYPE=<TCP/UDP>#			网络连接类型设置：只能是TCP或者UDP
-- AT+HEART=<time>#					    心跳包上报时间间隔设置：0～86400，单位s，设为0时表示不上报
-- AT+GPSNORMAL=<time>#				  看护模式下的GPS/LBS数据上报时间间隔：0～86400，单位s，设为0时表示不上报
-- AT+GPSSOS=<time>#				    SOS模式下的GPS/LBS数据上报时间间隔：0～86400，单位s，设为0时表示不上报
-- AT+GPSSET=<time>#				    SET模式下的GPS/LBS数据上报时间间隔：0～86400，单位s，设为0时表示不上报
-- AT+GPSREMOTE=<time>#				  REMOTE模式下的GPS/LBS数据上报时间间隔：0～86400，单位s，设为0时表示不上报
-- AT+RESTART=1#					      LTE模组重启指令

【更新说明】
-----------------------------
2024.04.03
1、修改atset.shut_down函数；
-----------------------------
2024.04.11
1、修复atset.shut_down函数的BUG；
]]


atset = {}

----------------------------全局函数----------------------------

-- LTE关机控制函数
--[[
mode：关机模式，字符串格式，0 自动重启，1 关机，2 待机
delay：LTE关机延迟时间，单位ms
]]
function atset.shut_down(mode,delay)
  -- 参数合法性判断
  local mode_num=tonumber(mode)
  if mode_num>2 or not mode_num then
    log.info("atset.shut_down Error",mode)
    return
  end

  -- 延迟关机：调用循环定时器，延迟delay时间后再发送关机指令
	if delay then
		sys.timerLoopStart(function() uart.write(1,"&SHUTD="..mode.."*") end, delay)
		
	-- 立刻关机：先发送一次关机指令，然后调用循环定时器，每500ms重复发送一次
	else
		uart.write(1,"&SHUTD="..mode.."*")
		sys.timerLoopStart(function() uart.write(1,"&SHUTD="..mode.."*") end, 500)
	end
end

-- AT指令处理函数
-- data 指令完整数据帧，默认格式AT+<CMD>=<DATA>#
-- 返回结果：
-- 设置指令：0 成功，1 失败；
-- 查询指令：<参数1> 0 成功，1 失败；<参数2> 查询到的数据
function atset.cmd_proc(data)
	-- 帧格式判断
	local eindex=string.find(data,"#",1,true)
	if not eindex or eindex ~= string.len(data) then return "1" end

	sindex=string.find(data,"AT+",1,true)
	if not sindex or sindex~=1 then return "1" end
	
	local mindex=string.find(data,"=",1,true)
	if not mindex then return  "1" end
	
	-- CMD截取
	local cmd=string.sub(data,sindex+3,mindex-1)
	if not cmd then return  "1" end
	
	-- 数据部分截取
	local sdata=string.sub(data,mindex+1,eindex-1)
	if not sdata then return  "1" end
	
	-- 打印解析出的指令及数据
	log.info("atset.cmd_proc",cmd,sdata)
	
	-- 指令处理：工作模式设置
	if cmd=="RUNMODE" then
		if sdata == "0" then			  -- 进入IDLE模式
			log.info("Mode_Ctrl SET","IDLE Mode")
			atset.shut_down("2",1000)

		elseif sdata == "1" then		-- 进入SET模式
			log.info("Mode_Ctrl SET","SET Mode")
      Run_mode = "SET"
      uart.write(1,"&MODES=3*")

		elseif sdata == "2" then		-- 进入REMOTE模式
			log.info("Mode_Ctrl SET","REMOTE Mode")
      Run_mode = "REMOTE"
      uart.write(1,"&MODES=4*")
			
		elseif sdata == "?" then		-- 查询指令
			return "0",Run_mode

		else
			return "1" 
		end

  -- 指令处理：服务器参数设置
	elseif  cmd=="SERVERSET" then		
		if sdata == "?" then
			return "0",Server_host..","..Server_port
		end
		
		local pindex=string.find(sdata,",",1,true)
		if not pindex or pindex==1 or pindex==string.len(sdata) then return "1" end
		Server_host = string.sub(sdata,1,pindex-1)
		Server_port = string.sub(sdata,pindex+1,-1)
		fskv.set("Server_host", Server_host)
    fskv.set("Server_port", Server_port)

	-- 指令处理：连接类型设置
	elseif  cmd=="SERVERTYPE" then
		if sdata == "?" then
			return "0",Server_type
		end
		if sdata == "TCP" or sdata == "UDP" then
			Server_type = sdata
			fskv.set("Server_type", Server_type)
		else
			return "1" 
		end
	
	-- 指令处理：心跳包上报时间间隔设置
	elseif  cmd=="HEART" then			
		if sdata == "?" then
			return "0",tostring(Report_time_heart)
		end
		local num = tonumber(sdata)
		if not num or num > 86400 then return "1" end
		Report_time_heart = num
		fskv.set("Report_time_heart", Report_time_heart)
		uart.write(1,"&HTBRE="..sdata.."*")
	
	-- 指令处理：看护模式下的GPS/LBS数据上报时间间隔设置
	elseif  cmd=="GPSNORMAL" then		
		if sdata == "?" then
			return "0",tostring(Report_time_gnss_normal)
		end
		local num = tonumber(sdata)
		if not num or num > 86400 then return "1" end
		Report_time_gnss_normal = num
		fskv.set("Report_time_gnss_normal", Report_time_gnss_normal)
		uart.write(1,"&GPSRE="..sdata.."*")

  -- 指令处理：SOS模式下的GPS/LBS数据上报时间间隔设置
	elseif  cmd=="GPSSOS" then			
		if sdata == "?" then
			return "0",tostring(Report_time_gnss_sos)
		end
		local num = tonumber(sdata)
		if not num or num > 86400 then return "1" end
		Report_time_gnss_sos = num
		fskv.set("Report_time_gnss_sos", Report_time_gnss_sos)

  -- 指令处理：SET模式下的GPS/LBS数据上报时间间隔设置
	elseif  cmd=="GPSSET" then			
		if sdata == "?" then
			return "0",tostring(Report_time_gnss_set)
		end
		local num = tonumber(sdata)
		if not num or num > 86400 then return "1" end
		Report_time_gnss_set = num
		fskv.set("Report_time_gnss_set", Report_time_gnss_set)

  -- 指令处理：REMOTE模式下的GPS/LBS数据上报时间间隔设置
	elseif  cmd=="GPSREMOTE" then		
		if sdata == "?" then
			return "0",tostring(Report_time_gnss_remote)
		end
		local num = tonumber(sdata)
		if not num or num > 86400 then return "1" end
		Report_time_gnss_remote = num
		fskv.set("Report_time_gnss_remote", Report_time_gnss_remote)

  -- 指令处理：LTE重启
	elseif cmd=="RESTART" then			
		if sdata == "1" then 
			atset.shut_down("0")
			sys.timerStart(rtos.reboot, 1000)
		else
			return "1" 
		end
	
	-- 无效指令
	else
		return "1" 
	end
	
	return "0" 
end

return atset






