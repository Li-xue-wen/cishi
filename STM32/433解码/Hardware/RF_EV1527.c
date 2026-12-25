#include "RF_EV1527.h"

/******************************************************************************
 * 极简验证版：不做 24bit 解码，只做 2 件事
 *   1. g_edge_cnt：PA0 上每过一个"宽度 >= 226μs 的有效边沿"就 +1
 *      → 主循环读这个计数，就能肉眼确认"DATA 线真的有波形在跳"
 *   2. g_sync_cnt：每识别到一个"EV1527 同步头（4T高 + 124T低）"就 +1
 *      → 主循环读这个计数，就能确认"波形不仅在跳，还是真 EV1527 帧格式"
 *
 * 同步头用 3 态状态机（比完整解码版少 1 态，非常简单）：
 *   IDLE         : 等上升沿 → SHIGH
 *   SHIGH        : 等下降沿 → 若宽度≈4T → SLOW；否则回 IDLE
 *   SLOW         : 等上升沿 → 若宽度≈124T → g_sync_cnt++ 并回 IDLE；否则回 IDLE
 *
 * 所有"极性反相"都在电平采样那里用宏 RF_DBG_INVERT_DATA 统一处理
 *****************************************************************************/
typedef enum { S_IDLE=0, S_SHIGH, S_SLOW } sync_state_t;

static volatile uint32_t     g_edge_cnt;
static volatile uint32_t     g_sync_cnt;
static volatile sync_state_t g_state;
static volatile uint16_t     g_last_tick;   /* TIM2 上次边沿 tick，16bit 减法自动回绕正确 */
static volatile uint8_t      g_last_level;  /* 上次边沿后电平（0/1，已经过 invert 处理）*/

/* 内部：读 TIM2 当前 16bit CNT (1μs/tick) —— 不用 inline，兼容 ARMCC V5 C90 模式 */
static uint16_t tim2_now(void) { return (uint16_t)TIM_GetCounter(TIM2); }

/* 内部：读 PA0 DATA 脚电平 → 按 RF_DBG_INVERT_DATA 反相 */
static uint8_t data_level(void)
{
    uint8_t v = (uint8_t)GPIO_ReadInputDataBit(GPIOA, GPIO_Pin_0);
#if RF_DBG_INVERT_DATA
    v = !v;
#endif
    return v;
}

/* 内部：状态机硬复位 */
static void reset_state(void)
{
    g_state      = S_IDLE;
    g_last_level = 0;
    g_last_tick  = tim2_now();
}

/******************************************************************************
 * 初始化：PA0 浮空输入 + EXTI0 双边沿 + TIM2 1μs 自由跑 + NVIC
 *****************************************************************************/
void RF_DBG_Init(void)
{
    GPIO_InitTypeDef         gpio;
    EXTI_InitTypeDef         exti;
    NVIC_InitTypeDef         nvic;
    TIM_TimeBaseInitTypeDef  tim;

    g_edge_cnt = 0;
    g_sync_cnt = 0;
    reset_state();

    /* 1. 时钟：GPIOA + AFIO + TIM2 */
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_AFIO, ENABLE);
    RCC_APB1PeriphClockCmd(RCC_APB1Periph_TIM2, ENABLE);

    /* 2. PA0 浮空输入 */
    gpio.GPIO_Mode  = GPIO_Mode_IN_FLOATING;
    gpio.GPIO_Pin   = GPIO_Pin_0;
    gpio.GPIO_Speed = GPIO_Speed_50MHz;
    GPIO_Init(GPIOA, &gpio);

    /* 3. EXTI Line0 ← PA0，双边沿触发 */
    GPIO_EXTILineConfig(GPIO_PortSourceGPIOA, GPIO_PinSource0);
    exti.EXTI_Line    = EXTI_Line0;
    exti.EXTI_Mode    = EXTI_Mode_Interrupt;
    exti.EXTI_Trigger = EXTI_Trigger_Rising_Falling;
    exti.EXTI_LineCmd = ENABLE;
    EXTI_Init(&exti);
    EXTI_ClearITPendingBit(EXTI_Line0);

    /* 4. NVIC：EXTI0 开，优先级 2（低一些没关系）*/
    nvic.NVIC_IRQChannel                   = EXTI0_IRQn;
    nvic.NVIC_IRQChannelPreemptionPriority = 2;
    nvic.NVIC_IRQChannelSubPriority        = 0;
    nvic.NVIC_IRQChannelCmd                = ENABLE;
    NVIC_Init(&nvic);

    /* 5. TIM2：72MHz / 72 = 1MHz = 1μs/tick，16bit 自由跑（≈65ms 回绕一次）*/
    TIM_TimeBaseStructInit(&tim);
    tim.TIM_Prescaler         = 71;
    tim.TIM_CounterMode       = TIM_CounterMode_Up;
    tim.TIM_Period            = 0xFFFF;
    tim.TIM_ClockDivision     = TIM_CKD_DIV1;
    TIM_TimeBaseInit(TIM2, &tim);
    TIM_SetCounter(TIM2, 0);
    TIM_Cmd(TIM2, ENABLE);

    g_last_tick = tim2_now();
    g_last_level = data_level();
}

/******************************************************************************
 * 对外 API：读计数 / 清计数
 *****************************************************************************/
uint32_t RF_DBG_GetEdgeCount(void)  { return g_edge_cnt; }
void     RF_DBG_ResetEdgeCount(void){ g_edge_cnt = 0; }
uint32_t RF_DBG_GetSyncCount(void)  { return g_sync_cnt; }
void     RF_DBG_ResetSyncCount(void){ g_sync_cnt = 0; }

/******************************************************************************
 * EXTI0 ISR：每个双边沿进来一次
 *   顺序：毛刺过滤 → edge_cnt++ → last_tick/level 更新 → 推进同步头状态机
 *****************************************************************************/
void EXTI0_IRQHandler(void)
{
    uint16_t now, dt;
    uint8_t  lvl;

    if (EXTI_GetITStatus(EXTI_Line0) == RESET) return;
    EXTI_ClearITPendingBit(EXTI_Line0);

    now = tim2_now();
    lvl = data_level();
    dt  = now - g_last_tick;   /* uint16_t 无符号减法：天然容忍 65ms 内 1 次回绕 */

    /* ---- 第 1 关：毛刺（<226μs）直接丢，不更新任何变量，保持"毛刺前"基准 ---- */
    if (dt < GLITCH_US) return;

    /* ---- 过了毛刺关：有效边沿，计数 +1，更新基准 ---- */
    g_edge_cnt++;
    g_last_tick  = now;
    g_last_level = lvl;

    /* ---- 第 2 步：推进 3 态同步头状态机 ---- */
    switch (g_state) {

    case S_IDLE:
        /* 只认上升沿（=同步头 HIGH 段起点）*/
        if (lvl == 1) g_state = S_SHIGH;
        return;

    case S_SHIGH:
        /* 应该收到 FALLING（=同步头 HIGH 段结束）*/
        if (lvl == 0) {
            if (dt >= RX_4T_MIN && dt <= RX_4T_MAX) {
                /* HIGH 宽度 ≈ 4T → 进入 SLOW 等 124T 低 */
                g_state = S_SLOW;
            } else {
                g_state = S_IDLE;  /* 宽不对，重来 */
            }
        } else {
            g_state = S_IDLE;      /* 连续 2 次 RISING：异常 */
        }
        return;

    case S_SLOW:
        /* 应该收到 RISING（=同步头 LOW 段结束）*/
        if (lvl == 1) {
            if (dt >= RX_SYNCLOW_MIN && dt <= RX_SYNCLOW_MAX) {
                /* ✅ 识别到一组同步头！计数 +1，然后回 IDLE（后面的 24bit 这里不管）*/
                g_sync_cnt++;
            }
            /* 不管 LOW 宽对不对，一到 RISING 就重新进入"可能是下一个同步头的 HIGH 起点" */
            g_state = S_SHIGH;  /* 注意是 S_SHIGH，不是 IDLE，避免丢掉级联 6 帧的下一帧开头 */
        } else {
            g_state = S_IDLE;    /* 连续 2 次 FALLING：异常 */
        }
        return;
    }
    /* 兜底：不应该到 */
    g_state = S_IDLE;
}
