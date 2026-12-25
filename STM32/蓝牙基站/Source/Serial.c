#include "stm32f10x.h"
#include <stdio.h>
#include <stdarg.h>
#include <string.h>

#define SERIAL_BUFFER_SIZE 8192

uint8_t Serial_RxBuffer[SERIAL_BUFFER_SIZE];
uint16_t Serial_RxHead = 0;
uint16_t Serial_RxTail = 0;
uint8_t Serial_RxFlag = 0;
uint32_t Serial_LastRxTime = 0;

void Serial_Init(void)
{
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_USART1, ENABLE);
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA, ENABLE);
	
	GPIO_InitTypeDef GPIO_InitStructure;
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_AF_PP;
	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_9;
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;
	GPIO_Init(GPIOA, &GPIO_InitStructure);
	
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_IPU;
	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_10;
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;
	GPIO_Init(GPIOA, &GPIO_InitStructure);
	
	USART_InitTypeDef USART_InitStructure;
	USART_InitStructure.USART_BaudRate = 115200;
	USART_InitStructure.USART_HardwareFlowControl = USART_HardwareFlowControl_None;
	USART_InitStructure.USART_Mode = USART_Mode_Tx | USART_Mode_Rx;
	USART_InitStructure.USART_Parity = USART_Parity_No;
	USART_InitStructure.USART_StopBits = USART_StopBits_1;
	USART_InitStructure.USART_WordLength = USART_WordLength_8b;
	USART_Init(USART1, &USART_InitStructure);
	
	USART_ITConfig(USART1, USART_IT_RXNE, ENABLE);
	USART_ITConfig(USART1, USART_IT_IDLE, ENABLE);
	
	NVIC_PriorityGroupConfig(NVIC_PriorityGroup_2);
	
	NVIC_InitTypeDef NVIC_InitStructure;
	NVIC_InitStructure.NVIC_IRQChannel = USART1_IRQn;
	NVIC_InitStructure.NVIC_IRQChannelCmd = ENABLE;
	NVIC_InitStructure.NVIC_IRQChannelPreemptionPriority = 1;
	NVIC_InitStructure.NVIC_IRQChannelSubPriority = 1;
	NVIC_Init(&NVIC_InitStructure);
	
	USART_Cmd(USART1, ENABLE);
}

void Serial_SendByte(uint8_t Byte)
{
	USART_SendData(USART1, Byte);
	while (USART_GetFlagStatus(USART1, USART_FLAG_TXE) == RESET);
}

void Serial_SendArray(uint8_t *Array, uint16_t Length)
{
	uint16_t i;
	for (i = 0; i < Length; i ++)
	{
		Serial_SendByte(Array[i]);
	}
}

void Serial_SendString(char *String)
{
	uint8_t i;
	for (i = 0; String[i] != '\0'; i ++)
	{
		Serial_SendByte(String[i]);
	}
}

uint32_t Serial_Pow(uint32_t X, uint32_t Y)
{
	uint32_t Result = 1;
	while (Y --)
	{
		Result *= X;
	}
	return Result;
}

void Serial_SendNumber(uint32_t Number, uint8_t Length)
{
	uint8_t i;
	for (i = 0; i < Length; i ++)
	{
		Serial_SendByte(Number / Serial_Pow(10, Length - i - 1) % 10 + '0');
	}
}

int fputc(int ch, FILE *f)
{
	Serial_SendByte(ch);
	return ch;
}

void Serial_Printf(char *format, ...)
{
	char String[100];
	va_list arg;
	va_start(arg, format);
	vsprintf(String, format, arg);
	va_end(arg);
	Serial_SendString(String);
}

uint16_t Serial_GetRxCount(void)
{
	uint16_t count;
	__disable_irq();
	count = (Serial_RxHead - Serial_RxTail + SERIAL_BUFFER_SIZE) % SERIAL_BUFFER_SIZE;
	__enable_irq();
	return count;
}

uint16_t Serial_ReadData(uint8_t *buf, uint16_t len)
{
	uint16_t i;
	__disable_irq();
	for (i = 0; i < len && Serial_RxHead != Serial_RxTail; i++)
	{
		buf[i] = Serial_RxBuffer[Serial_RxTail];
		Serial_RxTail = (Serial_RxTail + 1) % SERIAL_BUFFER_SIZE;
	}
	__enable_irq();
	return i;
}

void Serial_ClearBuffer(void)
{
	__disable_irq();
	Serial_RxHead = Serial_RxTail;
	Serial_RxFlag = 0;
	__enable_irq();
}

uint8_t Serial_CheckDataEnd(void)
{
	uint16_t count = Serial_GetRxCount();
	if (count < 4) return 0;
	
	uint8_t temp[4];
	uint16_t tail = Serial_RxTail;
	for(int i=0; i<4; i++)
	{
		temp[i] = Serial_RxBuffer[(tail + count - 4 + i) % SERIAL_BUFFER_SIZE];
	}
	
	if(temp[0] == '\r' && temp[1] == '\n' && temp[2] == 'O' && temp[3] == 'K')
	{
		return 1;
	}
	return 0;
}

void Serial_CheckTimeout(void)
{
	if (Serial_GetRxCount() > 0 && (millis() - Serial_LastRxTime) >= 2000)
	{
		Serial_RxFlag = 1;
	}
	
	if (Serial_CheckDataEnd())
	{
		Serial_RxFlag = 1;
	}
}

void USART1_IRQHandler(void)
{
	if (USART_GetITStatus(USART1, USART_IT_RXNE) == SET)
	{
		uint8_t data = USART_ReceiveData(USART1);
		uint16_t next_head = (Serial_RxHead + 1) % SERIAL_BUFFER_SIZE;
		if (next_head != Serial_RxTail)
		{
			Serial_RxBuffer[Serial_RxHead] = data;
			Serial_RxHead = next_head;
			Serial_LastRxTime = millis();
		}
		USART_ClearITPendingBit(USART1, USART_IT_RXNE);
	}
	
	if (USART_GetITStatus(USART1, USART_IT_IDLE) == SET)
	{
		if (Serial_GetRxCount() > 0)
		{
			Serial_RxFlag = 1;
		}
		USART_ReceiveData(USART1);
	}
}
