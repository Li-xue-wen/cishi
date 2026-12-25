################################################################################
# MRS Version: 2.5.0
# Automatically-generated file. Do not edit!
################################################################################

# Add inputs and outputs from these tool invocations to the build variables 
C_SRCS += \
../APP/broadcaster.c \
../APP/broadcaster_main.c 

C_DEPS += \
./APP/broadcaster.d \
./APP/broadcaster_main.d 

OBJS += \
./APP/broadcaster.o \
./APP/broadcaster_main.o 

DIR_OBJS += \
./APP/*.o \

DIR_DEPS += \
./APP/*.d \

DIR_EXPANDS += \
./APP/*.234r.expand \


# Each subdirectory must supply rules for building sources it contributes
APP/%.o: ../APP/%.c
	@	riscv-none-embed-gcc -march=rv32imac -mabi=ilp32 -mcmodel=medany -msmall-data-limit=8 -mno-save-restore -fmax-errors=20 -Os -fmessage-length=0 -fsigned-char -ffunction-sections -fdata-sections -fno-common -g -DDEBUG=1 -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Startup" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/APP/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/Broadcaster/Profile/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/StdPeriphDriver/inc" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/HAL/include" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/Ld" -I"e:/А¶СА/CH592EVT/EVT/EXAM/BLE/LIB" -I"e:/А¶СА/CH592EVT/EVT/EXAM/SRC/RVMSIS" -std=gnu99 -MMD -MP -MF"$(@:%.o=%.d)" -MT"$(@)" -c -o "$@" "$<"

