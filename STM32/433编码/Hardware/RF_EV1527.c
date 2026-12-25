#include "RF_EV1527.h"
#include "Delay.h"

/******************************************************************************
 * 内部辅助 —— 对 DATA 引脚输出精确个数的 T 高/低电平
 *   参数 t 以 EV1527_T_US (350μs) 为单位
 *****************************************************************************/
static inline void RF_HighT(uint8_t t)
{
    EV1527_DATA_H();
    Delay_us(EV1527_T_US * t);
}

static inline void RF_LowT(uint8_t t)
{
    EV1527_DATA_L();
    Delay_us(EV1527_T_US * t);
}

/******************************************************************************
 * 发送同步头 : 4T 高 + 124T 低
 *****************************************************************************/
static void EV1527_SendSync(void)
{
    RF_HighT(EV1527_SYNC_HIGH_T);
    RF_LowT(EV1527_SYNC_LOW_T);
}

/******************************************************************************
 * 发送 1 个 bit :
 *   0 = 1T 高 + 3T 低
 *   1 = 3T 高 + 1T 低
 *****************************************************************************/
static void EV1527_SendBit(uint8_t bit)
{
    if (bit) {
        RF_HighT(EV1527_BIT_HIGH_1);
        RF_LowT(EV1527_BIT_LOW_1);
    } else {
        RF_HighT(EV1527_BIT_HIGH_0);
        RF_LowT(EV1527_BIT_LOW_0);
    }
}

/******************************************************************************
 * 发送 1 帧完整 EV1527 数据（不含重复）
 *   帧结构 : [同步头] + [20bit 地址 MSB first] + [4bit 数据 MSB first]
 *****************************************************************************/
static void EV1527_SendOneFrame(uint32_t addr20, uint8_t data4)
{
    int8_t i;

    EV1527_SendSync();

    /* 地址码 20bit : 先发 A19, 最后发 A0 */
    for (i = EV1527_ADDR_BITS - 1; i >= 0; i--) {
        EV1527_SendBit((addr20 >> i) & 0x01);
    }

    /* 数据码 4bit : 先发 D3(K3), 最后发 D0(K0) */
    for (i = EV1527_DATA_BITS - 1; i >= 0; i--) {
        EV1527_SendBit((data4 >> i) & 0x01);
    }
}

/******************************************************************************
 * GPIO 初始化
 *****************************************************************************/
void RF_EV1527_Init(void)
{
    GPIO_InitTypeDef GPIO_InitStructure;

    RCC_APB2PeriphClockCmd(EV1527_GPIO_RCC, ENABLE);

    GPIO_InitStructure.GPIO_Mode  = GPIO_Mode_Out_PP;
    GPIO_InitStructure.GPIO_Pin   = EV1527_GPIO_PIN;
    GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;
    GPIO_Init(EV1527_GPIO_PORT, &GPIO_InitStructure);

    EV1527_DATA_L();   /* 空闲时 DATA=0，让 E160-T4MS1 进入休眠（0.01μA）*/
}

/******************************************************************************
 * 对外发送接口 —— 连续发送 repeat 帧
 *   发送期间关闭全局中断，保证 SysTick 忙等延时不被打断导致脉宽抖动。
 *   EV1527 帧长度约 224T ≈ 78.4ms；repeat=6 时约 470ms，可接受。
 *****************************************************************************/
void RF_EV1527_SendFrame(uint32_t addr20, uint8_t data4, uint8_t repeat)
{
    uint8_t i;
    uint32_t primask;

    /* 屏蔽无效位，避免外部传参带脏数据 */
    addr20 &= 0x000FFFFF;
    data4  &= 0x0F;
    if (repeat == 0) repeat = EV1527_DEFAULT_REPEAT;

    /* 保存 PRIMASK 并关全局中断，保证时序精确 */
    primask = __get_PRIMASK();
    __disable_irq();

    for (i = 0; i < repeat; i++) {
        EV1527_SendOneFrame(addr20, data4);
    }

    EV1527_DATA_L();   /* 发送完成拉低，模块进入休眠 */

    /* 恢复之前的中断状态 */
    if (!primask) __enable_irq();
}
