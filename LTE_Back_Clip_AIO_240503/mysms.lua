--- 模块功能：短信功能模块
--[[
更新说明：


]]

----------------------------本地函数----------------------------

--短信处理回调函数
--num 电话号码
--txt 短信内容
local function sms_handler(num, txt)
    log.info("sms_handler", num, txt)
    local result,checkdata=atset.cmd_proc(txt)    --指令解析
    if result=="0" then
      if checkdata then                           --查询成功，发送查询数据
        sms.send(num,txt.."\r\n".."OK"..","..checkdata)
      else                                        --设置成功，回复结果
        sms.send(num,txt.."\r\n".."OK")
      end
    else                                          --设置失败，回复结果
      sms.send(num,txt.."\r\n".."ERROR")
    end
end

----------------------------自动执行程序----------------------------

--短信处理回调函数注册
sms.setNewSmsCb(sms_handler)

