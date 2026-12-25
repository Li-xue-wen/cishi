-- 网络远程设置指令处理功能模块
--[[
更新说明：
23.12.19
1、Frame_code_Mode_Ctrl指令数据为0时，进入关机模式7，退出Keep_Run模式；
23.12.20
1、注销设备自动重启功能；
]]

netset = {}

----------------------------本地函数----------------------------

-- 远程指令处理函数
-- 返回值：
-- 参数1：0 成功，4 指令错误，5 数据错误
-- 参数2：0 重启，1 无需重启
local function Cmd_Todo(framecode,framedata)
    -- 运行模式设置：0 SHDN模式，1 SET模式，2 REMOTE模式，3 确认关机
    if framecode == Frame_code_Mode_Ctrl then
        if framedata == "0" then                            
            log.info("Mode_Ctrl SET","SHDN")
            atset.shut_down("2",2000)               -- 进入待机模式
			if Run_mode == "SOS" then
				SOS_Reply_OK = 1
			end
            return 0,1
        elseif framedata == "1" then
			log.info("Mode_Ctrl SET","SET")
            Run_mode = "SET"
            uart.write(1,"&MODES=3*")               -- 进入SET模式
            return 0,1
        elseif framedata == "2" then
			log.info("Mode_Ctrl SET","REMOTE")
            Run_mode = "REMOTE"
            uart.write(1,"&MODES=4*")               -- 进入REMOTE模式
            return 0,1
		elseif framedata == "3" then
			log.info("Mode_Ctrl SET","POWEROFF")
			if Run_mode == "POWEROFF" then
				atset.shut_down("1",2000)                   -- POWEROFF确认回复，设备关机
				return 0,1
			else
				return 4,1
			end
        else
            return 5,1
        end   

    -- 服务器参数设置：<IP>,<PORT>
    elseif framecode == Frame_code_Server_Set then
        local index = string.find(framedata,",",1,true)
        local slen  = string.len(framedata)
        if not index or index==1 or slen==index then 
            return 5,1 
        end
        Server_host = string.sub(framedata,1,index-1)
        Server_port = string.sub(framedata,index+1,-1)
        fskv.set("Server_host", Server_host)
        fskv.set("Server_port", Server_port)
		log.info("Server_Set SET",Server_host,Server_port)
        return 0,0
    
    -- 网络连接类型设置：TCP/UDP
    elseif framecode == Frame_code_Link_Type then
        if framedata == "TCP" or framedata == "UDP" then
			log.info("Server_type SET",framedata)
			if framedata == Server_type then
				return 0,1
			else
				Server_type = framedata
				fskv.set("Server_type", Server_type)
				return 0,0
			end
        else
            return 5,1
        end

    -- 心跳时间设置
    elseif framecode == Frame_code_Heart_Time_Set then
        local time = tonumber(framedata)
        if not time or time > 86400 then 
            return 5,1 
        end
        Report_time_heart = time
        fskv.set("Report_time_heart", Report_time_heart)
		log.info("Report_time_heart SET",Report_time_heart)
        uart.write(1,"&HTBRE="..framedata.."*")
        return 0,0

    -- GPS上报时间设置：Normal模式    
    elseif framecode == Frame_code_GPS_Normal_Set then
        local time = tonumber(framedata)
        if not time or time > 86400 then 
            return 5,1 
        end
        Report_time_gnss_normal = time
        fskv.set("Report_time_gnss_normal", Report_time_gnss_normal)
		log.info("Report_time_gnss_normal SET",Report_time_gnss_normal)
        uart.write(1,"&GPSRE="..framedata.."*")
        return 0,0

    -- GPS上报时间设置：SOS模式    
    elseif framecode == Frame_code_GPS_SOS_Set then
        local time = tonumber(framedata)
        if not time or time > 86400 then 
            return 5,1 
        end
        Report_time_gnss_sos = time
        fskv.set("Report_time_gnss_sos", Report_time_gnss_sos)
		log.info("Report_time_gnss_sos SET",Report_time_gnss_sos)
        return 0,0

    -- GPS上报时间设置：Set模式    
    elseif framecode == Frame_code_GPS_SET_Set then
        local time = tonumber(framedata)
        if not time or time > 86400 then 
            return 5,1 
        end
        Report_time_gnss_set = time
        fskv.set("Report_time_gnss_set", Report_time_gnss_set)
		log.info("Report_time_gnss_set SET",Report_time_gnss_set)
        return 0,0

    -- GPS上报时间设置：Remote模式    
    elseif framecode == Frame_code_GPS_Remote_Set then
        local time = tonumber(framedata)
        if not time or time > 86400 then 
            return 5,1 
        end
        Report_time_gnss_remote = time
        fskv.set("Report_time_gnss_remote", Report_time_gnss_remote)
		log.info("Report_time_gnss_remote SET",Report_time_gnss_remote)
        return 0,0
    
    -- 录音控制    
    elseif framecode == Frame_code_Record_Set then
        local time = tonumber(framedata)
		log.info("录音时间",time)
        if time~=10 and time~=20 and time~=30 then 
            return 5,1 
        end
        Record_time = time
        Record_enable = true
		return 0,1
    else
        return 4,1
    end
end

-- 远程指令处理结果上报函数
local function Cmd_Proc_Result_Publish(result)
    mysocket.Socket_insert_msg(Frame_code_Cmd_Ack,tostring(result))
end

local function crc32_string(originstr)
    --计算CRC32值，输出8位16进制数
    local crcvalue = string.format("%08x",crypto.crc32(originstr))
    local crcstring = string.format("%s",crcvalue)     --转成字符串形式输出
	return string.upper(crcstring)
end

-------------------------------全局函数-----------------------------------

-- 网络远程设置指令处理
-- 默认帧格式：<Frame_head>,<Device_Type>,<IMEI>,<Frame_code>,<Data>,<CRC32><Frame_end>
-- 返回结果：0 成功，1 帧格式错误，2 IMEI错误，3 CRC错误，4 指令错误，5 数据错误，6 设备类型错误
function netset.Cmd_Proc(data)
    -- 帧头检查
    local eindex=string.find(data,",",1,true)
    if not eindex then 
        Cmd_Proc_Result_Publish(1)
        return
    end
    if string.sub(data,1,eindex-1)~=Frame_head then
        Cmd_Proc_Result_Publish(1)
        return
    end

    -- 帧尾检查
    if string.sub(data,-1,-1)~=Frame_end then
        Cmd_Proc_Result_Publish(1)
        return
    end

    -- CRC检查
    local crc=crc32_string(string.sub(data,1,-10))
    if crc ~= string.sub(data,-9,-2) then
        Cmd_Proc_Result_Publish(3)
        return
    end

	-- 设备类型检查
    local sindex=eindex+1
    eindex=string.find(data,",",sindex,true)
    if not eindex then 
        Cmd_Proc_Result_Publish(1)
        return
    end
    if string.sub(data,sindex,eindex-1)~=Device_Type then
        Cmd_Proc_Result_Publish(6)
        return
    end

    -- IMEI检查
    local sindex=eindex+1
    eindex=string.find(data,",",sindex,true)
    if not eindex then 
        Cmd_Proc_Result_Publish(1)
        return
    end
    if string.sub(data,sindex,eindex-1)~=Device_imei then
        Cmd_Proc_Result_Publish(2)
        return
    end

    -- FRAME CODE截取
    local sindex=eindex+1
    eindex=string.find(data,",",sindex,true)
    if not eindex then 
        Cmd_Proc_Result_Publish(1)
        return
    end
    local framecode=string.sub(data,sindex,eindex-1)
    if not framecode then
        Cmd_Proc_Result_Publish(1)
        return
    end   

    -- DATA截取
    local framedata=string.sub(data,eindex+1,-11) 
    log.info("framedata",framedata)
	
    -- 指令处理
    local result,restart=Cmd_Todo(framecode,framedata)

    -- 结果上报
    Cmd_Proc_Result_Publish(result)

--[[
    -- 设备自动重启
    if restart == 0 then
        atset.shut_down("0")
        sys.timerStart(rtos.reboot, 1000)
    end
]]
end


return netset

