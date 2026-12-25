/*
 * 433 接收端 - 4字节帧解码（设备号匹配版）
 * SHUT 必须接 GND！
 * 串口：PA9(TX) -> USB-TTL RX，9600 8N1，共地
 * 帧结构：同步头 -> 0x5A -> 0x00 -> DEVICE_ID -> 0x55
 * 本设备为设备1，只响应 DEVICE_ID=0x01 的帧
 * 收到匹配帧后 PC13 LED 常亮5秒，超时自动熄灭
 */
#include "stm32f10x.h"
#include "../System/Delay.h"
#include <stdio.h>

#define DBG_INVERT           0
#define FRAME_HEAD           0x5A
#define FRAME_MID            0x00
#define FRAME_TAIL           0x55
#define MY_DEVICE_ID         0x01
#define LED_KEEP_MS          5000

#define LED_ON()   GPIO_ResetBits(GPIOC, GPIO_Pin_13)
#define LED_OFF()  GPIO_SetBits  (GPIOC, GPIO_Pin_13)

static void USART1_Init(void)
{
    GPIO_InitTypeDef  g; USART_InitTypeDef u;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_USART1, ENABLE);
    g.GPIO_Mode = GPIO_Mode_AF_PP; g.GPIO_Speed = GPIO_Speed_50MHz; g.GPIO_Pin = GPIO_Pin_9;
    GPIO_Init(GPIOA, &g);
    u.USART_BaudRate = 9600; u.USART_WordLength = USART_WordLength_8b;
    u.USART_StopBits = USART_StopBits_1; u.USART_Parity = USART_Parity_No;
    u.USART_Mode = USART_Mode_Tx; u.USART_HardwareFlowControl = USART_HardwareFlowControl_None;
    USART_Init(USART1, &u); USART_Cmd(USART1, ENABLE);
}
static __INLINE void uart_putc(uint8_t c)
{
    while (USART_GetFlagStatus(USART1, USART_FLAG_TXE) == RESET);
    USART_SendData(USART1, c);
}
static void uart_puts(const char *s) { while (*s) uart_putc((uint8_t)*s++); }

static void IO_Init(void)
{
    GPIO_InitTypeDef g;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_GPIOC, ENABLE);
    g.GPIO_Mode = GPIO_Mode_IN_FLOATING; g.GPIO_Pin = GPIO_Pin_0; GPIO_Init(GPIOA, &g);
    g.GPIO_Mode = GPIO_Mode_Out_PP; g.GPIO_Speed = GPIO_Speed_50MHz;
    g.GPIO_Pin = GPIO_Pin_1; GPIO_Init(GPIOA, &g); GPIO_ResetBits(GPIOA, GPIO_Pin_1);
    g.GPIO_Pin = GPIO_Pin_13; GPIO_Init(GPIOC, &g); LED_OFF();
}
static __INLINE uint8_t read_data(void)
{
    uint8_t v = GPIO_ReadInputDataBit(GPIOA, GPIO_Pin_0);
#if DBG_INVERT
    return !v;
#else
    return v;
#endif
}

int main(void)
{
    IO_Init();
    USART1_Init();
    char msg[64];
    int n = sprintf(msg, "\r\n=== 433 RX Start FRAME: 0x%02X 0x%02X DEVID 0x%02X MY_ID=0x%02X ===\r\n",
                    FRAME_HEAD, FRAME_MID, FRAME_TAIL, MY_DEVICE_ID);
    msg[n] = '\0'; uart_puts(msg);

    uint32_t tick_ms = 0;
    uint32_t led_timeout = 0;
    uint32_t next_hb = 5000;

    enum { S_WAIT_H, S_WAIT_L, S_GET_HEAD, S_GET_MID, S_GET_DEVID, S_GET_TAIL } state = S_WAIT_H;
    uint32_t edge_tick = 0;
    uint8_t  last_lvl = 0;
    uint8_t  bit_cnt = 0;
    uint8_t  rx_head = 0, rx_mid = 0, rx_devid = 0, rx_tail = 0;

    while (1)
    {
        Delay_ms(1); tick_ms++;

        /* ---- LED 超时控制 ---- */
        if (led_timeout > 0) {
            if (tick_ms >= led_timeout) {
                led_timeout = 0;
                LED_OFF();
                n = sprintf(msg, "[LED OFF] timeout %lums\r\n", tick_ms);
                msg[n] = '\0'; uart_puts(msg);
            }
        }

        /* ---- 边沿检测 ---- */
        uint8_t cur = read_data();
        if (cur != last_lvl)
        {
            uint32_t dur = tick_ms - edge_tick;
            edge_tick = tick_ms;
            last_lvl = cur;

            switch (state)
            {
                case S_WAIT_H:
                    if (cur == 0 && dur >= 7 && dur <= 20) state = S_WAIT_L;
                    break;

                case S_WAIT_L:
                    if (cur == 1) {
                        if (dur >= 1 && dur <= 5) {
                            state = S_GET_HEAD; bit_cnt = 0; rx_head = 0;
                        } else state = S_WAIT_H;
                    }
                    break;

                case S_GET_HEAD:
                case S_GET_MID:
                case S_GET_DEVID:
                case S_GET_TAIL:
                    if (cur == 0) {
                        uint8_t bit = (dur >= 2) ? 1 : 0;
                        if (state == S_GET_HEAD)   rx_head   = (uint8_t)((rx_head   << 1) | bit);
                        else if (state == S_GET_MID) rx_mid   = (uint8_t)((rx_mid   << 1) | bit);
                        else if (state == S_GET_DEVID) rx_devid = (uint8_t)((rx_devid << 1) | bit);
                        else                         rx_tail   = (uint8_t)((rx_tail   << 1) | bit);
                        if (++bit_cnt >= 8) {
                            if (state == S_GET_HEAD) {
                                if (rx_head == FRAME_HEAD) {
                                    state = S_GET_MID; bit_cnt = 0; rx_mid = 0;
                                } else {
                                    n = sprintf(msg, "[%lums][ERR] HEAD=0x%02X exp=0x%02X -> drop\r\n",
                                                tick_ms, rx_head, FRAME_HEAD);
                                    msg[n] = '\0'; uart_puts(msg);
                                    state = S_WAIT_H;
                                }
                            } else if (state == S_GET_MID) {
                                if (rx_mid == FRAME_MID) {
                                    state = S_GET_DEVID; bit_cnt = 0; rx_devid = 0;
                                } else {
                                    n = sprintf(msg, "[%lums][ERR] MID=0x%02X exp=0x%02X -> drop\r\n",
                                                tick_ms, rx_mid, FRAME_MID);
                                    msg[n] = '\0'; uart_puts(msg);
                                    state = S_WAIT_H;
                                }
                            } else if (state == S_GET_DEVID) {
                                state = S_GET_TAIL; bit_cnt = 0; rx_tail = 0;
                            } else {
                                state = S_WAIT_H;
                                GPIO_SetBits(GPIOA, GPIO_Pin_1); Delay_ms(10); GPIO_ResetBits(GPIOA, GPIO_Pin_1);
                                tick_ms += 10;

                                if (rx_tail == FRAME_TAIL) {
                                    n = sprintf(msg, "[%lums][FRAME OK] 0x%02X 0x%02X 0x%02X 0x%02X",
                                                tick_ms, rx_head, rx_mid, rx_devid, rx_tail);
                                    if (rx_devid == MY_DEVICE_ID) {
                                        n += sprintf(msg+n, " MATCH!");
                                        LED_ON();
                                        led_timeout = tick_ms + LED_KEEP_MS;
                                        n += sprintf(msg+n, " LED ON for %ds", LED_KEEP_MS/1000);
                                    } else {
                                        n += sprintf(msg+n, " skip (not my ID)");
                                    }
                                    n += sprintf(msg+n, "\r\n");
                                    msg[n] = '\0'; uart_puts(msg);
                                } else {
                                    n = sprintf(msg, "[%lums][ERR] TAIL=0x%02X exp=0x%02X frame=0x%02X 0x%02X 0x%02X -> drop\r\n",
                                                tick_ms, rx_tail, FRAME_TAIL, rx_head, rx_mid, rx_devid);
                                    msg[n] = '\0'; uart_puts(msg);
                                }
                            }
                        }
                    }
                    break;
            }
        }

        /* ---- 状态机超时 ---- */
        if (state != S_WAIT_H && (tick_ms - edge_tick) > 100) state = S_WAIT_H;

        /* ---- 5s 心跳 ---- */
        if (tick_ms >= next_hb) {
            next_hb = tick_ms + 5000;
            n = sprintf(msg, "[HB %lums] LED=%s (timeout=%lu)\r\n",
                        tick_ms, (led_timeout > 0) ? "ON" : "OFF", led_timeout);
            msg[n] = '\0'; uart_puts(msg);
        }
    }
}
