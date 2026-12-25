#ifndef __SERIAL_H
#define __SERIAL_H

#include <stdio.h>

extern uint8_t Serial_RxFlag;

void Serial_Init(void);
void Serial_SendByte(uint8_t Byte);
void Serial_SendArray(uint8_t *Array, uint16_t Length);
void Serial_SendString(char *String);
void Serial_SendNumber(uint32_t Number, uint8_t Length);
void Serial_Printf(char *format, ...);
uint16_t Serial_GetRxCount(void);
uint16_t Serial_ReadData(uint8_t *buf, uint16_t len);
void Serial_ClearBuffer(void);
void Serial_CheckTimeout(void);

#endif
