-- 配置参数功能模块
--[[
【***程序发布流程***】
1、myfota.lua文件：确认并修改PRODUCT_KEY；
2、main.lua文件：注销log打印功能；
3、config.lua文件：
（1）确认服务器参数；
（2）确认备用服务器是否开启，以及备用服务器参数；
（3）确认上报时间间隔默认值；
（4）确认掉电保存参数；
（5）确认设备类型；
【更新说明】
----------------------------
23.12.23
1、增加备用服务器参数；
----------------------------
24.04.01
1、增加系统参数更新使能功能的使用说明；


]]

-------------------------（1）服务器参数---------------------------
--临时测试参数
Server_host         	= "112.125.89.8"    -- 服务器IP或域名      
Server_port        	 	= "46496"           -- 服务器端口
Report_time_heart   	= 20     			      -- Heart数据上报时间间隔，单位s（临时修改：1800改为20）

--正式发布参数
--[[
Server_host         	= "116.62.161.117"  -- 服务器IP或域名      
Server_port        	 	= "9504"           	-- 服务器端口
Report_time_heart   	= 1800     			    -- Heart数据上报时间间隔，单位s
]]

Server_type           = "TCP"         	  -- 网络连接类型：TCP或UDP

-------------------------（2）备用服务器参数---------------------------
Backup_Server_Enable    = false           -- 备用服务器使能控制：true 启用，false 禁用
Backup_Server_host      = "0.0.0.0"  		  -- 备用服务器IP或域名      
Backup_Server_port      = "0"           	-- 备用服务器端口

-------------------------（3）上报时间间隔参数---------------------------
Report_time_gnss_normal	= 3600   			    -- 看护模式下GPS数据上报时间间隔，单位s
Report_time_gnss_sos    = 30     			    -- SOS模式下GPS数据上报时间间隔，单位s
Report_time_gnss_set    = 10     			    -- SET模式下GPS数据上报时间间隔，单位s
Report_time_gnss_remote	= 30     			    -- REMOTE模式下GPS数据上报时间间隔，单位s

-------------------------（4）掉电保存参数---------------------------
--系统参数更新使能：
--false：使用已保存的参数
--true：保存并使用当前设置的参数，注意需同步更新config_version的值，否则依旧只会使用已保存的参数
local config_update_flag = true
local config_version 	 = "24041101"

-------------------------（5）设备类型---------------------------
-- 设备类型：01 背夹式
Device_Type         = "01"

---------------------------【以下内容请勿修改】--------------------------------------

-------------------------设备基本参数---------------------------

-- 设备IMEI：上电后自动读取
Device_imei         = ""

-------------------------运行状态参数---------------------------

-- 设备当前工作模式：ACTI/POWERON/POWEROFF/HEART/GPS/SOS/SET/REMOTE/UDVOL
Run_mode			      = nil

-- 网络连接状态：true 已连接，false 断开     
Link_state          = false

-- GNSS定位状态：V 定位失效，A 定位有效
GNSS_state          = "V"

-- 电池容量：0~100
Bat_capacity        = 0

-- 录音使能状态：true 使能，false 禁用
Record_enable       = false

-- 录音时长：可选10/20/30s
Record_time			    = 0

-- SOS上报确认状态：0 待确认，1 服务器已确认，停止上报
SOS_Reply_OK		    = 0

-- FOTA升级结果：0 成功，1 连接失败，2 url错误，3 服务器断开，4 接收报文错误，5 VERSION格式错误
FOTA_Result			    = nil

-------------------------通信协议相关参数---------------------------
--基本帧格式：<Frame_head>,<Device_Type>,<IMEI>,<Frame_code>,<Data>,<CRC32><Frame_end>

--帧头及帧尾定义
Frame_head                   = "@POS"
Frame_end                    = "*"

--主动上报指令代码
Frame_code_HEART             = "00"
Frame_code_GPS               = "01"
Frame_code_LBS               = "02"
Frame_code_SOS               = "10"
Frame_code_RECORD            = "11"
Frame_code_Activate          = "12"
Frame_code_Poweron           = "13"
Frame_code_Poweroff          = "14"
Frame_code_Testmode          = "15"
Frame_code_Cmd_Ack           = "EE"		  --操作结果回复代码：0 成功，1 帧格式错误，2 IMEI错误，3 CRC错误，4 指令错误，5 数据错误，6 设备类型错误

--服务器下发指令代码
Frame_code_Mode_Ctrl         = "FF"     --工作模式：0 SHDN，1 SET，2 REMOTE，3 POWEROFF确认
Frame_code_Server_Set        = "FE"
Frame_code_Link_Type         = "FD"
Frame_code_Heart_Time_Set    = "FC"
Frame_code_GPS_Normal_Set    = "B1"
Frame_code_GPS_SOS_Set       = "B2"
Frame_code_GPS_SET_Set       = "B3"
Frame_code_GPS_Remote_Set    = "B4"
Frame_code_Record_Set    	   = "A0"		  --录音控制，时长可选10/20/30

-------------------------本地函数---------------------------

-- 系统参数初始化
local function config_init()
	local config_version_temp = fskv.get("config_version")
	log.info("config_version_temp",config_version_temp)
	
	if not config_version_temp then					-- 首次上电，保存默认参数
      fskv.set("config_version", config_version)
      fskv.set("Server_host", Server_host)
      fskv.set("Server_port", Server_port)
      fskv.set("Server_type", Server_type)
      fskv.set("Report_time_gnss_normal", Report_time_gnss_normal)
      fskv.set("Report_time_gnss_sos", Report_time_gnss_sos)
      fskv.set("Report_time_gnss_set", Report_time_gnss_set)
      fskv.set("Report_time_gnss_remote", Report_time_gnss_remote)
      fskv.set("Report_time_heart", Report_time_heart)
	else											-- 非首次上电，判断参数加载模式
		if not config_update_flag then
			Server_host=fskv.get("Server_host")
			Server_port=fskv.get("Server_port")
			Server_type=fskv.get("Server_type")
			Report_time_gnss_normal=fskv.get("Report_time_gnss_normal")
			Report_time_gnss_sos=fskv.get("Report_time_gnss_sos")
			Report_time_gnss_set=fskv.get("Report_time_gnss_set")
			Report_time_gnss_remote=fskv.get("Report_time_gnss_remote")
			Report_time_heart=fskv.get("Report_time_heart")
--			Undervoltage_flag=fskv.get("Undervoltage_flag")
			Device_imei=fskv.get("Device_imei")
		else
			if config_version ~= config_version_temp then
				log.info("config_update_flag true,para set")
				fskv.set("config_version", config_version)
				fskv.set("config_update_flag", config_update_flag)
				fskv.set("Server_host", Server_host)
				fskv.set("Server_port", Server_port)
				fskv.set("Server_type", Server_type)
				fskv.set("Report_time_gnss_normal", Report_time_gnss_normal)
				fskv.set("Report_time_gnss_sos", Report_time_gnss_sos)
				fskv.set("Report_time_gnss_set", Report_time_gnss_set)
				fskv.set("Report_time_gnss_remote", Report_time_gnss_remote)
				fskv.set("Report_time_heart", Report_time_heart)
--				fskv.set("Undervoltage_flag", Undervoltage_flag)
			else
				log.info("config_update_flag true,para get")
				Server_host=fskv.get("Server_host")
				Server_port=fskv.get("Server_port")
				Server_type=fskv.get("Server_type")
				Report_time_gnss_normal=fskv.get("Report_time_gnss_normal")
				Report_time_gnss_sos=fskv.get("Report_time_gnss_sos")
				Report_time_gnss_set=fskv.get("Report_time_gnss_set")
				Report_time_gnss_remote=fskv.get("Report_time_gnss_remote")
				Report_time_heart=fskv.get("Report_time_heart")
--				Undervoltage_flag=fskv.get("Undervoltage_flag")
				Device_imei=fskv.get("Device_imei")
			end
		end
	end
end

-------------------------自动执行程序---------------------------

-- 初始化存储
fskv.init()

--系统参数初始化
config_init()






