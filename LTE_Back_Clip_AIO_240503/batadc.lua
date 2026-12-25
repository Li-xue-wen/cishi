-- 电池容量检测模块
--[[
更新说明：

（待核对）
]]

---------------------------------本地变量-------------------------------

local vlist={}                              --电池容量查找表
local vbat_value_buf_list={}                --电池容量值缓存

local VPL=10                                --偏差补偿值

table.insert(vlist,{4160 -VPL *4,100})      --电池容量查找表赋值
table.insert(vlist,{4080 -VPL *4,95})
table.insert(vlist,{4000 -VPL *4,90})
table.insert(vlist,{3945 -VPL *3,85})
table.insert(vlist,{3890 -VPL *3,80})
table.insert(vlist,{3836 -VPL *3,75})
table.insert(vlist,{3797 -VPL *3,70})
table.insert(vlist,{3763 -VPL *2,65})
table.insert(vlist,{3730 -VPL *2,60})
table.insert(vlist,{3695 -VPL *2,55})
table.insert(vlist,{3660 -VPL *2,50})
table.insert(vlist,{3644 -VPL *2,45})
table.insert(vlist,{3629 -VPL,40})
table.insert(vlist,{3610 -VPL,35})
table.insert(vlist,{3592 -VPL,30})
table.insert(vlist,{3573 -VPL,25})
table.insert(vlist,{3555 -VPL,20})
table.insert(vlist,{3516 -VPL,15})
table.insert(vlist,{3478 -VPL,10})
table.insert(vlist,{3439 -VPL,5})

---------------------------------本地函数-------------------------------

--电池剩余电量采集函数
--单位百分比，例如70%，则此函数返回70
local function getCapacity()
    local vbat = adc.get(adc.CH_VBAT)           --获取电池电压值
    local capacity

    local upele,dwele=nil,nil                   --查找表
    for i=1,#vlist do
        upele,dwele=nil,nil
        if vbat >= vlist[i][1] then
            if i >1 then   upele = vlist[i-1]  end
            dwele = vlist[i]
            break
        end
    end

    if upele ==nil and dwele == nil then 
        capacity =1
    elseif upele == nil then
        capacity=100
    else
        local range = upele[1] - dwele[1]
        local delta = vbat     - dwele[1]
        capacity =  math.floor(  dwele[2] + (delta * 5/range ))
    end
    return  math.floor(capacity)
end

---------------------------------自动执行程序-------------------------------

adc.open(adc.CH_VBAT)                           --打开VBAT ADC功能

--电池电压检测任务
sys.taskInit(function()
	local bat_update = 0
	sys.wait(1000) 
    while 1 do
        local capacity_value = getCapacity()            --获取电池容量值
        table.insert(vbat_value_buf_list,capacity_value)
        if #vbat_value_buf_list>=20 then
          local sum_buf=0
          for i=1,#vbat_value_buf_list do
            sum_buf = sum_buf+vbat_value_buf_list[i]
          end
          sum_buf = sum_buf/20
          
          for i=1,#vbat_value_buf_list do
            if vbat_value_buf_list[i]>sum_buf*2 or vbat_value_buf_list[i]<sum_buf/2 then
              vbat_value_buf_list[i] = sum_buf
            end
          end
          
          sum_buf=0
          for i=#vbat_value_buf_list,1,-1 do
            sum_buf = sum_buf+table.remove(vbat_value_buf_list)
          end
          Bat_capacity = math.floor(sum_buf/20)
		  log.info("#vbat_value_buf_list",#vbat_value_buf_list)
          log.info("Bat_capacity",Bat_capacity)
          
          if Bat_capacity <= 5 and Undervoltage_flag==0 then		--电池首次欠压，记录欠压状态
            Undervoltage_flag = 1
            fskv.set("Undervoltage_flag", Undervoltage_flag)
			bat_update=0
          elseif Undervoltage_flag==1 then   						--处于欠压状态，需容量恢复至30%以上，才清除欠压状态
            if Bat_capacity >= 30 then
                Undervoltage_flag = 0
                fskv.set("Undervoltage_flag", Undervoltage_flag)
				bat_update=0
            end
          end
		  
		  if bat_update==0 then
			bat_update = 1
			uart.write(1,"&BATLV="..tostring(Undervoltage_flag).."*")
		  end
        end
        sys.wait(100) 
    end
end)




