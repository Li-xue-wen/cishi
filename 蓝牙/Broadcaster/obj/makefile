################################################################################
# MRS Version: 2.5.0
# Automatically-generated file. Do not edit!
################################################################################
-include ../makefile.init

RM := rm -rf

# All of the sources participating in the build are defined here
-include sources.mk
-include StdPeriphDriver/subdir.mk
-include Startup/subdir.mk
-include RVMSIS/subdir.mk
-include Profile/subdir.mk
-include LIB/subdir.mk
-include HAL/subdir.mk
-include APP/subdir.mk
-include subdir.mk
-include objects.mk

ifneq ($(MAKECMDGOALS),clean)
ifneq ($(strip $(S_DEPS)),)
-include $(S_DEPS)
endif
ifneq ($(strip $(S_UPPER_DEPS)),)
-include $(S_UPPER_DEPS)
endif
ifneq ($(strip $(ASM_DEPS)),)
-include $(ASM_DEPS)
endif
ifneq ($(strip $(ASM_UPPER_DEPS)),)
-include $(ASM_UPPER_DEPS)
endif
ifneq ($(strip $(C_DEPS)),)
-include $(C_DEPS)
endif
endif

-include ../makefile.defs

# Add inputs and outputs from these tool invocations to the build variables 
SECONDARY_FLASH += \
Broadcaster.hex \

SECONDARY_LIST += \
Broadcaster.lst \

SECONDARY_SIZE += \
Broadcaster.siz \


# All Target
all: 
	$(MAKE) --no-print-directory main-build 

main-build: Broadcaster.elf secondary-outputs

# Tool invocations
Broadcaster.elf: $(OBJS) $(USER_OBJS_ESCAPE)
	@	riscv-none-embed-gcc -march=rv32imac -mabi=ilp32 -mcmodel=medany -msmall-data-limit=8 -mno-save-restore -fmax-errors=20 -Os -fmessage-length=0 -fsigned-char -ffunction-sections -fdata-sections -fno-common -g -T "e:\А¶СА\CH592EVT\EVT\EXAM\SRC\Ld\Link.ld" -nostartfiles -Xlinker --gc-sections -L"e:\А¶СА\CH592EVT\EVT\EXAM\BLE\Broadcaster" -L"e:\А¶СА\CH592EVT\EVT\EXAM\BLE\LIB" -L"e:\А¶СА\CH592EVT\EVT\EXAM\SRC\StdPeriphDriver" -Xlinker --print-memory-usage -Wl,-Map,"Broadcaster.map" --specs=nano.specs --specs=nosys.specs -o "Broadcaster.elf" $(OBJS) $(LIBS)
Broadcaster.hex: Broadcaster.elf
	@	riscv-none-embed-objcopy -O ihex "Broadcaster.elf" "Broadcaster.hex"
Broadcaster.lst: Broadcaster.elf
	@	riscv-none-embed-objdump --source --all-headers --demangle --line-numbers --wide "Broadcaster.elf" > "Broadcaster.lst"
Broadcaster.siz: Broadcaster.elf
	riscv-none-embed-size --format=berkeley "Broadcaster.elf"

# Other Targets
clean:
	-$(RM) $(DIR_OBJS) $(SECONDARY_FLASH)$(SECONDARY_LIST)$(SECONDARY_SIZE) Broadcaster.elf
	-$(RM) $(DIR_EXPANDS) $(CALLGRAPH_DOT)
	-$(RM) $(DIR_DEPS)
secondary-outputs: $(SECONDARY_FLASH) $(SECONDARY_LIST) $(SECONDARY_SIZE)

.PHONY: all clean dependents

-include ../makefile.targets