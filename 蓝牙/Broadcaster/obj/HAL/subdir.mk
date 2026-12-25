################################################################################
# MRS Version: 2.5.0
# Automatically-generated file. Do not edit!
################################################################################

# Add inputs and outputs from these tool invocations to the build variables 
C_SRCS += \
e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/MCU.c \
e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/RTC.c \
e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/SLEEP.c 

C_DEPS += \
./HAL/MCU.d \
./HAL/RTC.d \
./HAL/SLEEP.d 

OBJS += \
./HAL/MCU.o \
./HAL/RTC.o \
./HAL/SLEEP.o 

DIR_OBJS += \
./HAL/*.o \

DIR_DEPS += \
./HAL/*.d \

DIR_EXPANDS += \
./HAL/*.234r.expand \


# Each subdirectory must supply rules for building sources it contributes
HAL/MCU.o: e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/MCU.c
	@	riscv-none-embed-gcc -march=rv32imac -mabi=ilp32 -mcmodel=medany -msmall-data-limit=8 -mno-save-restore -fmax-errors=20 -Os -fmessage-length=0 -fsigned-char -ffunction-sections -fdata-sections -fno-common -g -DDEBUG=1 -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Startup" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/APP/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/Profile/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/StdPeriphDriver/inc" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Ld" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/LIB" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/RVMSIS" -std=gnu99 -MMD -MP -MF"$(@:%.o=%.d)" -MT"$(@)" -c -o "$@" "$<"
HAL/RTC.o: e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/RTC.c
	@	riscv-none-embed-gcc -march=rv32imac -mabi=ilp32 -mcmodel=medany -msmall-data-limit=8 -mno-save-restore -fmax-errors=20 -Os -fmessage-length=0 -fsigned-char -ffunction-sections -fdata-sections -fno-common -g -DDEBUG=1 -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Startup" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/APP/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/Profile/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/StdPeriphDriver/inc" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Ld" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/LIB" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/RVMSIS" -std=gnu99 -MMD -MP -MF"$(@:%.o=%.d)" -MT"$(@)" -c -o "$@" "$<"
HAL/SLEEP.o: e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/SLEEP.c
	@	riscv-none-embed-gcc -march=rv32imac -mabi=ilp32 -mcmodel=medany -msmall-data-limit=8 -mno-save-restore -fmax-errors=20 -Os -fmessage-length=0 -fsigned-char -ffunction-sections -fdata-sections -fno-common -g -DDEBUG=1 -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Startup" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/APP/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/Profile/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/StdPeriphDriver/inc" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Ld" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/LIB" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/RVMSIS" -std=gnu99 -MMD -MP -MF"$(@:%.o=%.d)" -MT"$(@)" -c -o "$@" "$<"

