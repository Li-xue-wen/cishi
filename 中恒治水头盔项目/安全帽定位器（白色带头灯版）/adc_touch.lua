local adc_pin_0 = 1
sys.taskInit(function()
    adc.open(adc_pin_0) 
    local touchFlg_last=0
    while true do
        local adcValue=adc.get(adc_pin_0)
        log.debug("adc", "adc" .. tostring(adc_pin_0), adcValue)
        if adcValue>1000 then
            touchFlg=1
        else
            touchFlg=0
        end
        if touchFlg_last~=touchFlg then
            local touchStatus="01"
            if adcValue>1000 then touchStatus="01" else touchStatus="02" end
            protocols.pushTouchStatus(touchStatus)
        end
        touchFlg_last=touchFlg
        sys.wait(3000)
    end
end)