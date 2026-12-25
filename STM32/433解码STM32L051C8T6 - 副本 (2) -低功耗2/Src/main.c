/* USER CODE BEGIN Header */
/**
  ******************************************************************************
  * @file           : main.c
  * @brief          : Main program body
  ******************************************************************************
  */
/* USER CODE END Header */
#include "main.h"
#include "usart.h"
#include "gpio.h"
#include <stdio.h>

#define FRAME_HEAD           0x5A
#define FRAME_MID            0x00
#define FRAME_TAIL           0x55
#define MY_DEVICE_ID         0x04
/* ========== ???? ========== */
#define LED_RUN_PIN          GPIO_PIN_13      // PC13 ???? LED
#define LED_RUN_PORT         GPIOC
#define LED_ALARM_PIN        GPIO_PIN_5       // PA5 ?? LED
#define LED_ALARM_PORT       GPIOA
#define BEEP_PIN             GPIO_PIN_12      // PB12 ???
#define BEEP_PORT            GPIOB
#define KEY_PIN              GPIO_PIN_8       // PB8 ??(????)
#define KEY_PORT             GPIOB
#define RF_DATA_PIN          GPIO_PIN_0       // PA0 433???? DATA
#define RF_DATA_PORT         GPIOA

#define LED_RUN_OFF()   HAL_GPIO_WritePin(LED_RUN_PORT, LED_RUN_PIN, GPIO_PIN_RESET)
#define LED_RUN_ON()    HAL_GPIO_WritePin(LED_RUN_PORT, LED_RUN_PIN, GPIO_PIN_SET)
#define LED_ALARM_ON()  HAL_GPIO_WritePin(LED_ALARM_PORT, LED_ALARM_PIN, GPIO_PIN_RESET)
#define LED_ALARM_OFF() HAL_GPIO_WritePin(LED_ALARM_PORT, LED_ALARM_PIN, GPIO_PIN_SET)
#define BEEP_ON()       HAL_GPIO_WritePin(BEEP_PORT, BEEP_PIN, GPIO_PIN_RESET)
#define BEEP_OFF()      HAL_GPIO_WritePin(BEEP_PORT, BEEP_PIN, GPIO_PIN_SET)
#define KEY_PRESSED()   (HAL_GPIO_ReadPin(KEY_PORT, KEY_PIN) == GPIO_PIN_RESET)
#define read_data()     HAL_GPIO_ReadPin(RF_DATA_PORT, RF_DATA_PIN)

#define SLEEP_DURATION_MS    5000    // ????5??
#define WAKE_DURATION_MS     500     // ????0.5??

void SystemClock_Config(void);
void EnterSleepMode(uint32_t ms);
void ExitSleepMode(void);

int main(void)
{
    HAL_Init();
    SystemClock_Config();
    MX_GPIO_Init();
    MX_USART2_UART_Init();

    /* ????:???/????? */
    LED_RUN_OFF();
    LED_ALARM_OFF();
    BEEP_OFF();

    char msg[64];
    int n = sprintf(msg, "\r\n=== 433 RX Start ID=0x%02X ===\r\n", MY_DEVICE_ID);
    msg[n] = '\0'; printf("%s", msg);

    /* ====== ???? ====== */
    enum {
        STATE_IDLE,          // ??,??????
        STATE_ALARM          // ???(????)
    } system_state = STATE_IDLE;

    uint32_t last_alarm_toggle = 0;   // ????????
    uint32_t alarm_toggle_state = 0;  // 0=?, 1=?

    /* ====== 433 ????? ====== */
    enum { S_WAIT_H, S_WAIT_L, S_GET_HEAD, S_GET_MID, S_GET_DEVID, S_GET_TAIL } rf_state = S_WAIT_H;
    uint32_t edge_tick = 0;
    uint8_t last_lvl = 0;
    uint8_t bit_cnt = 0;
    uint8_t rx_head = 0, rx_mid = 0, rx_devid = 0, rx_tail = 0;

    /* ====== ???? ====== */
    enum {
        LOWPWR_AWAKE,        // ????:?????433??
        LOWPWR_SLEEP         // ????:????
    } lp_state = LOWPWR_AWAKE;

    uint32_t wake_start_tick = 0;

    while (1)
    {
        uint32_t tick_ms = HAL_GetTick();

        if (system_state == STATE_ALARM) {
            if (tick_ms - last_alarm_toggle >= 500) {
                last_alarm_toggle = tick_ms;
                alarm_toggle_state = !alarm_toggle_state;
                if (alarm_toggle_state) {
                    LED_ALARM_ON();
                    BEEP_ON();
                } else {
                    LED_ALARM_OFF();
                    BEEP_OFF();
                }
            }

            if (KEY_PRESSED()) {
                system_state = STATE_IDLE;
                LED_ALARM_OFF();
                BEEP_OFF();
                printf("[KEY] Alarm canceled\r\n");
                while (KEY_PRESSED()) {
                    HAL_Delay(10);
                }
            }

            uint8_t cur = read_data();
            if (cur != last_lvl) {
                uint32_t dur = tick_ms - edge_tick;
                edge_tick = tick_ms;
                last_lvl = cur;
                rf_state = S_WAIT_H;
            }
            continue;
        }

        /* ============================================================
         *  ????
         * ============================================================ */
        if (lp_state == LOWPWR_AWAKE) {
            wake_start_tick = tick_ms;
            LED_RUN_ON();
            HAL_Delay(50);
            LED_RUN_OFF();
            printf("[WAKE %lums] Start, duration=%dms\r\n", tick_ms, WAKE_DURATION_MS);

            while (HAL_GetTick() - wake_start_tick < WAKE_DURATION_MS) {
                tick_ms = HAL_GetTick();

                if (KEY_PRESSED()) {
                    break;
                }

                uint8_t cur = read_data();
                if (cur != last_lvl) {
                    uint32_t dur = tick_ms - edge_tick;
                    edge_tick = tick_ms;
                    last_lvl = cur;

                    switch (rf_state) {
                        case S_WAIT_H:
                            if (cur == 0 && dur >= 7 && dur <= 20) rf_state = S_WAIT_L;
                            break;

                        case S_WAIT_L:
                            if (cur == 1) {
                                if (dur >= 1 && dur <= 5) {
                                    rf_state = S_GET_HEAD;
                                    bit_cnt = 0;
                                    rx_head = 0;
                                } else {
                                    rf_state = S_WAIT_H;
                                }
                            }
                            break;

                        case S_GET_HEAD:
                        case S_GET_MID:
                        case S_GET_DEVID:
                        case S_GET_TAIL:
                            if (cur == 0) {
                                uint8_t bit = (dur >= 2) ? 1 : 0;
                                if (rf_state == S_GET_HEAD) rx_head = (uint8_t)((rx_head << 1) | bit);
                                else if (rf_state == S_GET_MID) rx_mid = (uint8_t)((rx_mid << 1) | bit);
                                else if (rf_state == S_GET_DEVID) rx_devid = (uint8_t)((rx_devid << 1) | bit);
                                else rx_tail = (uint8_t)((rx_tail << 1) | bit);

                                if (++bit_cnt >= 8) {
                                    if (rf_state == S_GET_HEAD) {
                                        if (rx_head == FRAME_HEAD) {
                                            rf_state = S_GET_MID;
                                            bit_cnt = 0;
                                            rx_mid = 0;
                                        } else {
                                            rf_state = S_WAIT_H;
                                        }
                                    } else if (rf_state == S_GET_MID) {
                                        if (rx_mid == FRAME_MID) {
                                            rf_state = S_GET_DEVID;
                                            bit_cnt = 0;
                                            rx_devid = 0;
                                        } else {
                                            rf_state = S_WAIT_H;
                                        }
                                    } else if (rf_state == S_GET_DEVID) {
                                        rf_state = S_GET_TAIL;
                                        bit_cnt = 0;
                                        rx_tail = 0;
                                    } else {
                                        rf_state = S_WAIT_H;
                                        if (rx_tail == FRAME_TAIL) {
                                            if (rx_devid == MY_DEVICE_ID) {
                                                system_state = STATE_ALARM;
                                                last_alarm_toggle = tick_ms;
                                                alarm_toggle_state = 0;
                                                printf("[%lums] MATCH! ID=0x%02X -> ALARM ON\r\n",
                                                       tick_ms, rx_devid);
                                                break;
                                            }
                                        }
                                    }
                                }
                            }
                            break;
                    }
                }

                if (rf_state != S_WAIT_H && (tick_ms - edge_tick) > 100) {
                    rf_state = S_WAIT_H;
                }

                if (system_state == STATE_ALARM) break;
            }

            if (system_state == STATE_ALARM) {
                LED_RUN_OFF();
                continue;
            }

            lp_state = LOWPWR_SLEEP;
        }

        /* ============================================================
         *  ????
         * ============================================================ */
        if (lp_state == LOWPWR_SLEEP) {
            LED_RUN_OFF();
            LED_ALARM_OFF();
            BEEP_OFF();
            printf("[SLEEP %lums] Enter SLEEP mode, duration=%dms\r\n", HAL_GetTick(), SLEEP_DURATION_MS);

            EnterSleepMode(SLEEP_DURATION_MS);

            ExitSleepMode();
            printf("[WAKE %lums] Wake from SLEEP mode\r\n", HAL_GetTick());

            lp_state = LOWPWR_AWAKE;
        }
    }
}

/**
  * @brief System Clock Configuration (?? HSI + PLL ?? 32MHz)
  */
void SystemClock_Config(void)
{
    RCC_OscInitTypeDef RCC_OscInitStruct = {0};
    RCC_ClkInitTypeDef RCC_ClkInitStruct = {0};

    __HAL_PWR_VOLTAGESCALING_CONFIG(PWR_REGULATOR_VOLTAGE_SCALE1);

    RCC_OscInitStruct.OscillatorType = RCC_OSCILLATORTYPE_HSI;
    RCC_OscInitStruct.HSIState = RCC_HSI_ON;
    RCC_OscInitStruct.HSICalibrationValue = RCC_HSICALIBRATION_DEFAULT;
    RCC_OscInitStruct.PLL.PLLState = RCC_PLL_ON;
    RCC_OscInitStruct.PLL.PLLSource = RCC_PLLSOURCE_HSI;
    RCC_OscInitStruct.PLL.PLLMUL = RCC_PLLMUL_4;
    RCC_OscInitStruct.PLL.PLLDIV = RCC_PLLDIV_2;
    if (HAL_RCC_OscConfig(&RCC_OscInitStruct) != HAL_OK) {
        Error_Handler();
    }

    RCC_ClkInitStruct.ClockType = RCC_CLOCKTYPE_HCLK | RCC_CLOCKTYPE_SYSCLK
                                | RCC_CLOCKTYPE_PCLK1 | RCC_CLOCKTYPE_PCLK2;
    RCC_ClkInitStruct.SYSCLKSource = RCC_SYSCLKSOURCE_PLLCLK;
    RCC_ClkInitStruct.AHBCLKDivider = RCC_SYSCLK_DIV1;
    RCC_ClkInitStruct.APB1CLKDivider = RCC_HCLK_DIV1;
    RCC_ClkInitStruct.APB2CLKDivider = RCC_HCLK_DIV1;

    if (HAL_RCC_ClockConfig(&RCC_ClkInitStruct, FLASH_LATENCY_1) != HAL_OK) {
        Error_Handler();
    }

    /* ???? Systick */
    HAL_SYSTICK_Config(HAL_RCC_GetHCLKFreq() / 1000);
    HAL_SYSTICK_CLKSourceConfig(SYSTICK_CLKSOURCE_HCLK);
    HAL_NVIC_SetPriority(SysTick_IRQn, 0, 0);
}

void Error_Handler(void) { while (1); }

#ifdef USE_FULL_ASSERT
void assert_failed(uint8_t *file, uint32_t line) {}
#endif

/**
  * @brief 进入SLEEP低功耗模式
  * @param ms: 睡眠时间(毫秒)
  * 使用SysTick中断唤醒，不使用任何外部时钟
  * PB12拉高：使433模块进入低功耗模式
  */
void EnterSleepMode(uint32_t ms)
{
    HAL_GPIO_WritePin(BEEP_PORT, BEEP_PIN, GPIO_PIN_SET);
    
    __HAL_PWR_CLEAR_FLAG(PWR_FLAG_WU);
    
    uint32_t start_tick = HAL_GetTick();
    while ((HAL_GetTick() - start_tick) < ms)
    {
        __WFI();
    }
}

/**
  * @brief 从SLEEP模式唤醒后恢复系统
  * PB12拉低：使433模块恢复工作
  */
void ExitSleepMode(void)
{
    HAL_GPIO_WritePin(BEEP_PORT, BEEP_PIN, GPIO_PIN_RESET);
}
