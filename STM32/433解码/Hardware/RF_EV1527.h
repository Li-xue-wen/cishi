#ifndef __RF_EV1527_H
#define __RF_EV1527_H

#include "stm32f10x.h"

/* =========== 调试开关 =========== */
/* 改这里就能试"接收模块输出反相"—— 90% 的"有信号但解不出"都是这个坑！
   0 = 正常极性：发射高 = 接收高
   1 = 反相读取：发射高 = 接收低（部分接收模块出厂自带反相器）*/
#define RF_DBG_INVERT_DATA   0

/* EV1527 T=350μs，±35% 容差（和完整解码版一致，数值直接抄过来）*/
#define T_US             350
#define T_MIN            ((T_US * 65) / 100)   /* 227μs */
#define T_MAX            ((T_US * 135) / 100)  /* 472μs */
#define RX_4T_MIN        (4 * T_MIN - 2)       /* 906μs  */
#define RX_4T_MAX        (4 * T_MAX + 2)       /* 1890μs */
#define RX_SYNCLOW_MIN   (124 * T_MIN)         /* 28148μs ≈ 28.1ms */
#define RX_SYNCLOW_MAX   (124 * T_MAX)         /* 58528μs ≈ 58.5ms */
#define GLITCH_US        (T_MIN - 1)           /* <226μs 当毛刺丢 */

/* =========== 对外 API =========== */
void     RF_DBG_Init(void);              /* PA0 EXTI双边沿 + TIM2 1μs tick + NVIC 启动 */
uint32_t RF_DBG_GetEdgeCount(void);      /* 读：过毛刺关的有效边沿总数（>= 226μs 的跳变才算）*/
void     RF_DBG_ResetEdgeCount(void);    /* 清边沿计数 */
uint32_t RF_DBG_GetSyncCount(void);      /* 读：检测到的 EV1527 同步头总数（4T高+124T低才+1）*/
void     RF_DBG_ResetSyncCount(void);    /* 清同步头计数 */

#endif
