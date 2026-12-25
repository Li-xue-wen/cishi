#ifndef __RF_EV1527_H
#define __RF_EV1527_H

#include "stm32f10x.h"

/******************************************************************************
 * EV1527 编码协议参数（兼容亿佰特 E160-T4MS1 / T4FS1 模块）
 * 振荡电阻 Rosc = 200kΩ 时，T ≈ 350μs
 *****************************************************************************/
#define EV1527_T_US             350     /* 基本脉冲宽度 T (μs) */
#define EV1527_SYNC_HIGH_T      4       /* 同步头高电平 = 4T    */
#define EV1527_SYNC_LOW_T       124     /* 同步头低电平 = 124T   */
#define EV1527_BIT_HIGH_0       1       /* bit0 高电平 = 1T      */
#define EV1527_BIT_LOW_0        3       /* bit0 低电平 = 3T      */
#define EV1527_BIT_HIGH_1       3       /* bit1 高电平 = 3T      */
#define EV1527_BIT_LOW_1        1       /* bit1 低电平 = 1T      */
#define EV1527_ADDR_BITS        20      /* 地址码位数 */
#define EV1527_DATA_BITS        4       /* 数据码位数 */
#define EV1527_DEFAULT_REPEAT   6       /* 默认每帧连续发送次数 */

/******************************************************************************
 * 433MHz 发射数据引脚 —— 接 E160-T4MS1 的 DATA 脚
 *   这里使用 PA0（推挽输出 3.3V）
 *   如需换脚，只需改下面 4 个宏
 *****************************************************************************/
#define EV1527_GPIO_PORT        GPIOA
#define EV1527_GPIO_PIN         GPIO_Pin_0
#define EV1527_GPIO_RCC         RCC_APB2Periph_GPIOA

#define EV1527_DATA_H()         GPIO_SetBits(EV1527_GPIO_PORT, EV1527_GPIO_PIN)
#define EV1527_DATA_L()         GPIO_ResetBits(EV1527_GPIO_PORT, EV1527_GPIO_PIN)

/******************************************************************************
 * 对外 API
 *****************************************************************************/
void RF_EV1527_Init(void);

/**
  * @brief  发送一帧 EV1527 编码
  * @param  addr20 : 20bit 地址码 (低 20 位有效, 0x00000 ~ 0xFFFFF)
  * @param  data4  : 4bit 按键数据 (低 4 位有效, 0x0 ~ 0xF)
  *                 bit0=K0, bit1=K1, bit2=K2, bit3=K3
  * @param  repeat : 连续发送帧数 (建议 4~8, 丢包重发提升接收率)
  * @retval 无
  * @note   调用期间会暂时关闭全局中断，保证时序不被打断；
  *         发送完成后恢复中断。单次 6 帧约需 6*78ms ≈ 470ms。
  */
void RF_EV1527_SendFrame(uint32_t addr20, uint8_t data4, uint8_t repeat);

#endif
