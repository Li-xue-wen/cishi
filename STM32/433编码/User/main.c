/*
 * 433 发射端 - 带帧头校验的 2 字节帧（彻底杜绝"改字节不生效"+"噪声误帧"）
 *
 * 帧结构（每帧 2 字节，16bit）：
 *   [同步头] 高 10ms + 低 2ms
 *   [HEAD 字节 固定=0x5A] 8 bit（bit7 先）
 *   [DATA 字节 = 0x02（直接硬编码，不用宏不用变量！）] 8 bit（bit7 先）
 *     → 合法帧必须 HEAD==0x5A，噪声绝不可能碰巧拼出 0x5A + 数据连续 2 次！
 *
 * 肉眼自检：PC13 LED 节奏 = DATA 字节值
 *   DATA=0x01 → 1Hz（亮500/灭500）
 *   DATA=0x02 → 2Hz（亮250/灭250，★ 现在就是这个！）
 *
 * 串口（PA9→USB-TTL RX）9600 8N1：每轮发射会打印 [TX] send 4x HEAD=0x5A DATA=0x02
 * SHUT 引脚必须接 GND
 */
#include "stm32f10x.h"
#include "../System/Delay.h"
#include <stdio.h>

#define LED_ON()   GPIO_ResetBits(GPIOC, GPIO_Pin_13)
#define LED_OFF()  GPIO_SetBits  (GPIOC, GPIO_Pin_13)
#define TX_HIGH()  GPIO_SetBits  (GPIOA, GPIO_Pin_0)
#define TX_LOW()   GPIO_ResetBits(GPIOA, GPIO_Pin_0)

/* =================== ★ 4字节帧格式 ★ =================== */
/* 帧结构：0x5A 0x00 DEVICE_ID 0x55 */
#define FRAME_HEAD     0x5A
#define FRAME_MID      0x00
#define FRAME_DEVID    0x02
#define FRAME_TAIL     0x55

/* ---------------- 串口1 9600 8N1 ---------------- */
static void USART1_Init(void)
{
    GPIO_InitTypeDef  g; USART_InitTypeDef u;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_USART1, ENABLE);
    g.GPIO_Mode = GPIO_Mode_AF_PP; g.GPIO_Speed = GPIO_Speed_50MHz; g.GPIO_Pin = GPIO_Pin_9; GPIO_Init(GPIOA, &g);
    u.USART_BaudRate = 9600; u.USART_WordLength = USART_WordLength_8b; u.USART_StopBits = USART_StopBits_1;
    u.USART_Parity = USART_Parity_No; u.USART_Mode = USART_Mode_Tx; u.USART_HardwareFlowControl = USART_HardwareFlowControl_None;
    USART_Init(USART1, &u); USART_Cmd(USART1, ENABLE);
}
static __INLINE void uart_putc(uint8_t c) { while (USART_GetFlagStatus(USART1, USART_FLAG_TXE) == RESET); USART_SendData(USART1, c); }
static void uart_puts(const char *s) { while (*s) uart_putc((uint8_t)*s++); }

/* ---------------- GPIO ---------------- */
static void IO_Init(void)
{
    GPIO_InitTypeDef g;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_GPIOC, ENABLE);
    g.GPIO_Mode = GPIO_Mode_Out_PP; g.GPIO_Speed = GPIO_Speed_50MHz;
    g.GPIO_Pin = GPIO_Pin_0; GPIO_Init(GPIOA, &g); TX_LOW();   /* DATA 发射 */
    g.GPIO_Pin = GPIO_Pin_1; GPIO_Init(GPIOA, &g); GPIO_ResetBits(GPIOA, GPIO_Pin_1); /* 每发一帧闪 1ms */
    g.GPIO_Pin = GPIO_Pin_13; GPIO_Init(GPIOC, &g); LED_OFF(); /* PC13 肉眼自检 LED */
}
static uint16_t blink_half_ms(uint8_t b)
{
    switch (b) { case 0x01: return 500; case 0x02: return 250; default: return 167; }
}

/* ---------------- 发送协议（1 bit）---------------- */
static void send_bit(uint8_t b)
{
    if (b) { TX_HIGH(); Delay_ms(3); TX_LOW(); Delay_ms(1); }   /* bit1: 高3 + 低1 ms */
    else   { TX_HIGH(); Delay_ms(1); TX_LOW(); Delay_ms(1); }   /* bit0: 高1 + 低1 ms */
}
/* 发 1 字节（MSB 先）*/
static void send_u8(uint8_t byte)
{
    for (int8_t i = 7; i >= 0; i--) send_bit( (byte >> i) & 0x01 );
}
/* 发完整帧：同步头 + HEAD + MID + DEVID + TAIL（4 字节，32bit）*/
static void send_frame(void)
{
    TX_HIGH(); Delay_ms(10);   /* 同步头高 10ms */
    TX_LOW();  Delay_ms(2);    /* 同步头低 2ms */
    send_u8(FRAME_HEAD);       /* 帧头 0x5A */
    send_u8(FRAME_MID);        /* 中间字节 0x00 */
    send_u8(FRAME_DEVID);      /* 设备号 */
    send_u8(FRAME_TAIL);       /* 帧尾 0x55 */
}

int main(void)
{
    IO_Init();
    USART1_Init();
    char msg[80];
    int n = sprintf(msg, "\r\n[TX Start] Frame: 0x%02X 0x%02X 0x%02X 0x%02X\r\n",
                    FRAME_HEAD, FRAME_MID, FRAME_DEVID, FRAME_TAIL);
    msg[n] = '\0'; uart_puts(msg);

    uint32_t tick_ms = 0;
    uint32_t next_tx = 0;
    uint16_t TX_PERIOD = 800;

    while (1)
    {
        Delay_ms(1); tick_ms++;

        if (tick_ms >= next_tx)
        {
            next_tx = tick_ms + TX_PERIOD;
            n = sprintf(msg, "[TX %lums] send 4x: 0x%02X 0x%02X 0x%02X 0x%02X\r\n",
                        tick_ms, FRAME_HEAD, FRAME_MID, FRAME_DEVID, FRAME_TAIL);
            msg[n]='\0'; uart_puts(msg);

            for (uint8_t i=0;i<4;i++)
            {
                send_frame();
                GPIO_SetBits(GPIOA, GPIO_Pin_1); Delay_ms(1); GPIO_ResetBits(GPIOA, GPIO_Pin_1);
                tick_ms++; Delay_ms(30); tick_ms += 30;
            }
        }
    }
}
