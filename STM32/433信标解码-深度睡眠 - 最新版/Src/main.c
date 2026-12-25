/* USER CODE BEGIN Header */
/**
  ******************************************************************************
  * @file           : main.c
  * @brief          : Main program body
  ******************************************************************************
  * @attention
  *
  * <h2><center>&copy; Copyright (c) 2019 STMicroelectronics.
  * All rights reserved.</center></h2>
  *
  * This software component is licensed by ST under BSD 3-Clause license,
  * the "License"; You may not use this file except in compliance with the
  * License. You may obtain a copy of the License at:
  *                        opensource.org/licenses/BSD-3-Clause
  *
  ******************************************************************************
  */
/* USER CODE END Header */

/* Includes ------------------------------------------------------------------*/
#include "main.h"

/* Private includes ----------------------------------------------------------*/
/* USER CODE BEGIN Includes */
#include <stdio.h>
/* USER CODE END Includes */

/* Private typedef -----------------------------------------------------------*/
/* USER CODE BEGIN PTD */

/* USER CODE END PTD */

/* Private define ------------------------------------------------------------*/
/* USER CODE BEGIN PD */

#define FRAME_HEAD           0x5A
#define FRAME_MID            0x00
#define FRAME_TAIL           0x55

#define MY_DEVICE_ID         0x01  //设备ID

#define LED_ALARM_PIN        GPIO_PIN_5
#define LED_ALARM_PORT       GPIOA
#define KEY_PIN              GPIO_PIN_8
#define KEY_PORT             GPIOB
#define RF_DATA_PIN          GPIO_PIN_0
#define RF_DATA_PORT         GPIOA

#define LED_ALARM_ON()       HAL_GPIO_WritePin(LED_ALARM_PORT, LED_ALARM_PIN, GPIO_PIN_RESET)
#define LED_ALARM_OFF()      HAL_GPIO_WritePin(LED_ALARM_PORT, LED_ALARM_PIN, GPIO_PIN_SET)
#define KEY_PRESSED()        (HAL_GPIO_ReadPin(KEY_PORT, KEY_PIN) == GPIO_PIN_RESET)
#define read_data()          HAL_GPIO_ReadPin(RF_DATA_PORT, RF_DATA_PIN)

/* USER CODE END PD */

/* Private macro -------------------------------------------------------------*/
/* USER CODE BEGIN PM */

/* USER CODE END PM */

/* Private variables ---------------------------------------------------------*/

/* USER CODE BEGIN PV */

typedef enum {
    STATE_IDLE,
    STATE_ALARM,
    STATE_DEEP_SLEEP
} SystemState;

typedef enum {
    S_WAIT_H, S_WAIT_L, S_GET_HEAD, S_GET_MID, S_GET_DEVID, S_GET_CHK, S_GET_TAIL
} RFState;

/* 全局变量：存储休眠分钟数 */
static uint16_t g_sleep_minutes = 0;

/* USER CODE END PV */

/* Private function prototypes -----------------------------------------------*/
void SystemClock_Config(void);
static void MX_GPIO_Init(void);
static void MX_USART2_UART_Init(void);
static void MX_RTC_Init(void);
static void MX_ADC1_Init(void);
static uint8_t LSE_Test(void);

UART_HandleTypeDef huart2;
RTC_HandleTypeDef hrtc;
ADC_HandleTypeDef hadc1;
/* USER CODE BEGIN PFP */

/* USER CODE END PFP */

/* Private user code ---------------------------------------------------------*/
/* USER CODE BEGIN 0 */
static void MX_ADC1_Init(void)
{
  ADC_ChannelConfTypeDef sConfig = {0};

  __HAL_RCC_ADC1_CLK_ENABLE();

  hadc1.Instance = ADC1;
  hadc1.Init.ClockPrescaler = ADC_CLOCK_ASYNC_DIV1;
  hadc1.Init.Resolution = ADC_RESOLUTION_12B;
  hadc1.Init.DataAlign = ADC_DATAALIGN_RIGHT;
  hadc1.Init.ScanConvMode = 0U;
  hadc1.Init.EOCSelection = ADC_EOC_SINGLE_CONV;
  hadc1.Init.LowPowerAutoWait = DISABLE;
  hadc1.Init.LowPowerAutoPowerOff = DISABLE;
  hadc1.Init.ContinuousConvMode = DISABLE;
  hadc1.Init.DiscontinuousConvMode = DISABLE;
  hadc1.Init.ExternalTrigConv = ADC_SOFTWARE_START;
  hadc1.Init.ExternalTrigConvEdge = ADC_EXTERNALTRIGCONVEDGE_NONE;
  hadc1.Init.DMAContinuousRequests = DISABLE;
  hadc1.Init.Overrun = ADC_OVR_DATA_PRESERVED;
  hadc1.Init.LowPowerFrequencyMode = DISABLE;
  hadc1.Init.SamplingTime = ADC_SAMPLETIME_160CYCLES_5;
  hadc1.Init.OversamplingMode = DISABLE;
  hadc1.Init.Oversample.Ratio = ADC_OVERSAMPLING_RATIO_2;
  hadc1.Init.Oversample.RightBitShift = ADC_RIGHTBITSHIFT_NONE;
  hadc1.Init.Oversample.TriggeredMode = ADC_TRIGGEREDMODE_SINGLE_TRIGGER;
  if (HAL_ADC_Init(&hadc1) != HAL_OK)
  {
    Error_Handler();
  }

  sConfig.Channel = ADC_CHANNEL_17;
  sConfig.Rank = ADC_RANK_CHANNEL_NUMBER;
  if (HAL_ADC_ConfigChannel(&hadc1, &sConfig) != HAL_OK)
  {
    Error_Handler();
  }

  /* Enable VREFINT */
  ADC->CCR |= ADC_CCR_VREFEN;

  /* ADC 校准（必须在使能前完成） */
  HAL_ADCEx_Calibration_Start(&hadc1, ADC_SINGLE_ENDED);
}

static uint8_t LSE_Test(void)
{
  uint32_t start_tick;

  HAL_PWR_EnableBkUpAccess();
  __HAL_RCC_LSE_CONFIG(RCC_LSE_ON);

  start_tick = HAL_GetTick();
  while (__HAL_RCC_GET_FLAG(RCC_FLAG_LSERDY) == RESET)
  {
    if ((HAL_GetTick() - start_tick) >= LSE_STARTUP_TIMEOUT)
    {
      __HAL_RCC_LSE_CONFIG(RCC_LSE_OFF);
      return 0U;
    }
  }

  __HAL_RCC_RTC_CONFIG(RCC_RTCCLKSOURCE_LSE);
  return 1U;
}

/* 读取电池电压，返回单位: 0.1V (例如 31 表示 3.1V) */
static uint16_t Read_Battery_Voltage(void)
{
  uint32_t adc_value = 0;
  uint16_t vdd_x10;

  HAL_ADC_Start(&hadc1);
  if (HAL_ADC_PollForConversion(&hadc1, 100) == HAL_OK)
  {
    adc_value = HAL_ADC_GetValue(&hadc1);
  }
  HAL_ADC_Stop(&hadc1);

  /* 防除零：转换失败时返回 0 */
  if (adc_value == 0) return 0;

  /* VDD = (VREFINT * 4096) / ADC_VALUE  (VREFINT ≈ 1.2V) */
  /* 计算 VDD * 10 = (12 * 4096) / ADC_VALUE */
  vdd_x10 = (uint16_t)((12UL * 4096UL) / adc_value);

  return vdd_x10;
}
/* USER CODE END 0 */

/**
  * @brief  The application entry point.
  * @retval int
  */
int main(void)
{
  /* USER CODE BEGIN 1 */

  /* USER CODE END 1 */
  

  /* MCU Configuration--------------------------------------------------------*/

  /* Reset of all peripherals, Initializes the Flash interface and the Systick. */
  HAL_Init();

  /* USER CODE BEGIN Init */

  /* USER CODE END Init */

  /* Configure the system clock */
  SystemClock_Config();

  /* USER CODE BEGIN SysInit */

  /* USER CODE END SysInit */

  /* Initialize all configured peripherals */
  MX_GPIO_Init();
  MX_USART2_UART_Init();
  /* USER CODE BEGIN 2 */

  /* PC13 低电平点亮 LED；没有检测到 LSE 时保持高电平。 */
  if (LSE_Test() == 0U)
  {
    HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET);
    while (1)
    {
      /* LSE 未起振，LED 保持熄灭。 */
    }
  }

  MX_RTC_Init();
  MX_ADC1_Init();

  /* USER CODE END 2 */

  /* Infinite loop */
  /* USER CODE BEGIN WHILE */
  while (1)
  {
    SystemState system_state = STATE_IDLE;
    uint32_t last_alarm_toggle = 0;
    uint8_t alarm_toggle_state = 0;

    while (system_state == STATE_IDLE) {
      HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_RESET);
      HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_RESET);
      HAL_Delay(50U);
      HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET);
      HAL_Delay(50U);

      RFState rf_state = S_WAIT_H;
      uint32_t edge_tick = HAL_GetTick();
      uint8_t last_lvl = read_data();
      uint8_t bit_cnt = 0;
      uint8_t rx_head = 0, rx_mid = 0, rx_devid = 0, rx_chk = 0, rx_tail = 0;
      uint32_t wake_start = HAL_GetTick();

      while ((HAL_GetTick() - wake_start) < 500U) {
        uint32_t tick_ms = HAL_GetTick();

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
            case S_GET_CHK:
            case S_GET_TAIL:
              if (cur == 0) {
                uint8_t bit = (dur >= 2) ? 1 : 0;
                if (rf_state == S_GET_HEAD) rx_head = (uint8_t)((rx_head << 1) | bit);
                else if (rf_state == S_GET_MID) rx_mid = (uint8_t)((rx_mid << 1) | bit);
                else if (rf_state == S_GET_DEVID) rx_devid = (uint8_t)((rx_devid << 1) | bit);
                else if (rf_state == S_GET_CHK) rx_chk = (uint8_t)((rx_chk << 1) | bit);
                else rx_tail = (uint8_t)((rx_tail << 1) | bit);

                if (++bit_cnt >= 8) {
                  if (rf_state == S_GET_HEAD) {
                    if (rx_head == FRAME_HEAD || rx_head == 0xFF) {
                      rf_state = S_GET_MID;
                      bit_cnt = 0;
                      rx_mid = 0;
                    } else {
                      rf_state = S_WAIT_H;
                    }
                  } else if (rf_state == S_GET_MID) {
                    if (rx_head == 0xFF || rx_mid == FRAME_MID) {
                      rf_state = S_GET_DEVID;
                      bit_cnt = 0;
                      rx_devid = 0;
                    } else {
                      rf_state = S_WAIT_H;
                    }
                  } else if (rf_state == S_GET_DEVID) {
                    rf_state = S_GET_CHK;
                    bit_cnt = 0;
                    rx_chk = 0;
                  } else if (rf_state == S_GET_CHK) {
                    uint8_t expected_chk = (rx_head + rx_mid + rx_devid) & 0xFF;
                    if (rx_chk == expected_chk) {
                      rf_state = S_GET_TAIL;
                      bit_cnt = 0;
                      rx_tail = 0;
                    } else {
                      rf_state = S_WAIT_H;
                    }
                  } else {
                    rf_state = S_WAIT_H;
                    if (rx_tail == FRAME_TAIL) {
                      if (rx_head == FRAME_HEAD && rx_mid == FRAME_MID && rx_devid == MY_DEVICE_ID) {
                        system_state = STATE_ALARM;
                        last_alarm_toggle = tick_ms;
                        alarm_toggle_state = 0;
                        HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_SET);
                        {
                          char uart_buf[48];
                          int len = snprintf(uart_buf, sizeof(uart_buf),
                                            "[ALARM] MATCH! ID=0x%02X\r\n", rx_devid);
                          HAL_UART_Transmit(&huart2, (uint8_t *)uart_buf,
                                            (uint16_t)len, HAL_MAX_DELAY);
                        }
                        break;
                      }
                      else if (rx_head == 0xFF) {
                        g_sleep_minutes = (rx_mid << 8) | rx_devid;
                        if (g_sleep_minutes > 0) {
                          system_state = STATE_DEEP_SLEEP;
                          {
                            char msg[48];
                            int n = sprintf(msg, "[SLEEP] Set %u min\r\n", g_sleep_minutes);
                            HAL_UART_Transmit(&huart2, (uint8_t *)msg, (uint16_t)n, HAL_MAX_DELAY);
                          }
                        }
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

        if (system_state == STATE_ALARM || system_state == STATE_DEEP_SLEEP) break;
      }

      if (system_state == STATE_ALARM) break;
      if (system_state == STATE_DEEP_SLEEP) break;

      HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET);
      HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_SET);

      /* 短休眠：4 秒唤醒（保持原有逻辑） */
      if (HAL_RTCEx_SetWakeUpTimer_IT(&hrtc, 4U,
                                      RTC_WAKEUPCLOCK_CK_SPRE_16BITS) != HAL_OK)
      {
        Error_Handler();
      }

      HAL_SuspendTick();
      HAL_PWR_EnterSTOPMode(PWR_LOWPOWERREGULATOR_ON, PWR_STOPENTRY_WFI);
      HAL_ResumeTick();
      SystemClock_Config();
      HAL_RTCEx_DeactivateWakeUpTimer(&hrtc);

      HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_RESET);

      /* 读取电池电压并打印 */
      {
        uint16_t vdd = Read_Battery_Voltage();
        char vdd_buf[32];
        int vdd_len = snprintf(vdd_buf, sizeof(vdd_buf), "Bat: %u.%uV\r\n", vdd / 10, vdd % 10);
        HAL_UART_Transmit(&huart2, (uint8_t *)vdd_buf, (uint16_t)vdd_len, 100);
      }
    }

    /* ---- 报警状态 ---- */
    while (system_state == STATE_ALARM) {
      uint32_t tick_ms = HAL_GetTick();
      uint32_t period = tick_ms % 4000U;

      if (period < 400U) {
        if (!alarm_toggle_state) {
          alarm_toggle_state = 1U;
          LED_ALARM_ON();
          HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_RESET);
        }
      } else {
        if (alarm_toggle_state) {
          alarm_toggle_state = 0U;
          LED_ALARM_OFF();
          HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET);
        }
      }

      if (KEY_PRESSED()) {
        system_state = STATE_IDLE;
        LED_ALARM_OFF();
        HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET);
        HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_RESET);
        HAL_UART_Transmit(&huart2, (uint8_t *)"[KEY] Alarm canceled\r\n",
                          22U, HAL_MAX_DELAY);
        while (KEY_PRESSED()) {
          HAL_Delay(10U);
        }
      }
    }

    /* ---- ★ 深度睡眠状态（仅通过 RTC 定时唤醒） ---- */
    while (system_state == STATE_DEEP_SLEEP) {
      HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET);
      HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_SET);
      HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET);

      /* ★ 如果分钟数为 0，直接退出睡眠循环（不应发生，仅防御）★ */
      if (g_sleep_minutes == 0) {
        system_state = STATE_IDLE;
        break;
      }

      // 1. 获取当前 RTC 时间
      RTC_TimeTypeDef sTime = {0};
      RTC_DateTypeDef sDate = {0};
      HAL_RTC_GetTime(&hrtc, &sTime, RTC_FORMAT_BIN);
      HAL_RTC_GetDate(&hrtc, &sDate, RTC_FORMAT_BIN);

      // 2. 计算唤醒时间（当前时间 + g_sleep_minutes 分钟）
      uint32_t total_seconds = g_sleep_minutes * 60U;
      uint32_t current_seconds = sTime.Hours * 3600U + sTime.Minutes * 60U + sTime.Seconds;
      uint32_t wakeup_seconds = (current_seconds + total_seconds) % 86400U;

      sTime.Hours = wakeup_seconds / 3600U;
      sTime.Minutes = (wakeup_seconds % 3600U) / 60U;
      sTime.Seconds = wakeup_seconds % 60U;

      // 3. 设置闹钟 A
      RTC_AlarmTypeDef sAlarm = {0};
      sAlarm.AlarmTime = sTime;
      sAlarm.AlarmMask = RTC_ALARMMASK_NONE;
      sAlarm.AlarmDateWeekDaySel = RTC_ALARMDATEWEEKDAYSEL_DATE;
      sAlarm.AlarmDateWeekDay = sDate.Date;
      sAlarm.Alarm = RTC_ALARM_A;

      if (HAL_RTC_SetAlarm_IT(&hrtc, &sAlarm, RTC_FORMAT_BIN) != HAL_OK) {
        Error_Handler();
      }

      // 4. 进入 STOP 模式，闹钟唤醒
      HAL_SuspendTick();
      HAL_PWR_EnterSTOPMode(PWR_LOWPOWERREGULATOR_ON, PWR_STOPENTRY_WFI);
      HAL_ResumeTick();
      SystemClock_Config();
      MX_USART2_UART_Init();

      // 5. 唤醒后清除闹钟标志并禁用闹钟
      __HAL_RTC_ALARM_CLEAR_FLAG(&hrtc, RTC_FLAG_ALRAF);
      HAL_RTC_DeactivateAlarm(&hrtc, RTC_ALARM_A);

      // 6. 恢复状态
      HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_RESET);
      HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET);
      HAL_UART_Transmit(&huart2, (uint8_t *)"[WAKEUP]\r\n", 10U, HAL_MAX_DELAY);

      /* 读取电池电压并打印 */
      {
        uint16_t vdd = Read_Battery_Voltage();
        char vdd_buf[32];
        int vdd_len = snprintf(vdd_buf, sizeof(vdd_buf), "Bat: %u.%uV\r\n", vdd / 10, vdd % 10);
        HAL_UART_Transmit(&huart2, (uint8_t *)vdd_buf, (uint16_t)vdd_len, 100);
      }

      system_state = STATE_IDLE;
    }
    /* USER CODE BEGIN 3 */
  }
  /* USER CODE END 3 */
}

/**
  * @brief System Clock Configuration
  * @retval None
  */
void SystemClock_Config(void)
{
  RCC_OscInitTypeDef RCC_OscInitStruct = {0};
  RCC_ClkInitTypeDef RCC_ClkInitStruct = {0};

  __HAL_PWR_VOLTAGESCALING_CONFIG(PWR_REGULATOR_VOLTAGE_SCALE1);
  RCC_OscInitStruct.OscillatorType = RCC_OSCILLATORTYPE_MSI;
  RCC_OscInitStruct.MSIState = RCC_MSI_ON;
  RCC_OscInitStruct.MSICalibrationValue = 0;
  RCC_OscInitStruct.MSIClockRange = RCC_MSIRANGE_5;
  RCC_OscInitStruct.PLL.PLLState = RCC_PLL_NONE;
  if (HAL_RCC_OscConfig(&RCC_OscInitStruct) != HAL_OK)
  {
    Error_Handler();
  }
  RCC_ClkInitStruct.ClockType = RCC_CLOCKTYPE_HCLK|RCC_CLOCKTYPE_SYSCLK
                              |RCC_CLOCKTYPE_PCLK1|RCC_CLOCKTYPE_PCLK2;
  RCC_ClkInitStruct.SYSCLKSource = RCC_SYSCLKSOURCE_MSI;
  RCC_ClkInitStruct.AHBCLKDivider = RCC_SYSCLK_DIV1;
  RCC_ClkInitStruct.APB1CLKDivider = RCC_HCLK_DIV1;
  RCC_ClkInitStruct.APB2CLKDivider = RCC_HCLK_DIV1;

  if (HAL_RCC_ClockConfig(&RCC_ClkInitStruct, FLASH_LATENCY_0) != HAL_OK)
  {
    Error_Handler();
  }
}

/**
  * @brief GPIO Initialization Function
  * @param None
  * @retval None
  */
static void MX_GPIO_Init(void)
{
  GPIO_InitTypeDef GPIO_InitStruct = {0};

  __HAL_RCC_GPIOC_CLK_ENABLE();
  __HAL_RCC_GPIOA_CLK_ENABLE();
  __HAL_RCC_GPIOB_CLK_ENABLE();

  HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET);
  HAL_GPIO_WritePin(GPIOA, GPIO_PIN_8, GPIO_PIN_RESET);
  HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET);
  HAL_GPIO_WritePin(GPIOA, GPIO_PIN_5, GPIO_PIN_SET);

  GPIO_InitStruct.Pin = GPIO_PIN_13;
  GPIO_InitStruct.Mode = GPIO_MODE_OUTPUT_PP;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  GPIO_InitStruct.Speed = GPIO_SPEED_FREQ_LOW;
  HAL_GPIO_Init(GPIOC, &GPIO_InitStruct);

  GPIO_InitStruct.Pin = GPIO_PIN_8;
  GPIO_InitStruct.Mode = GPIO_MODE_OUTPUT_PP;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  GPIO_InitStruct.Speed = GPIO_SPEED_FREQ_LOW;
  HAL_GPIO_Init(GPIOA, &GPIO_InitStruct);

  GPIO_InitStruct.Pin = GPIO_PIN_12;
  GPIO_InitStruct.Mode = GPIO_MODE_OUTPUT_PP;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  GPIO_InitStruct.Speed = GPIO_SPEED_FREQ_LOW;
  HAL_GPIO_Init(GPIOB, &GPIO_InitStruct);

  GPIO_InitStruct.Pin = GPIO_PIN_5;
  GPIO_InitStruct.Mode = GPIO_MODE_OUTPUT_PP;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  GPIO_InitStruct.Speed = GPIO_SPEED_FREQ_LOW;
  HAL_GPIO_Init(GPIOA, &GPIO_InitStruct);

  GPIO_InitStruct.Pin = GPIO_PIN_0;
  GPIO_InitStruct.Mode = GPIO_MODE_INPUT;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  HAL_GPIO_Init(GPIOA, &GPIO_InitStruct);

  /* Configure PA1 for ADC input (Battery voltage measurement) */
  GPIO_InitStruct.Pin = GPIO_PIN_1;
  GPIO_InitStruct.Mode = GPIO_MODE_ANALOG;
  GPIO_InitStruct.Pull = GPIO_NOPULL;
  HAL_GPIO_Init(GPIOA, &GPIO_InitStruct);

  GPIO_InitStruct.Pin = GPIO_PIN_8;
  GPIO_InitStruct.Mode = GPIO_MODE_INPUT;
  GPIO_InitStruct.Pull = GPIO_PULLUP;
  GPIO_InitStruct.Speed = GPIO_SPEED_FREQ_LOW;
  HAL_GPIO_Init(GPIOB, &GPIO_InitStruct);

}

/**
  * @brief USART2 Initialization Function
  * @retval None
  */
static void MX_USART2_UART_Init(void)
{
  huart2.Instance = USART2;
  huart2.Init.BaudRate = 115200U;
  huart2.Init.WordLength = UART_WORDLENGTH_8B;
  huart2.Init.StopBits = UART_STOPBITS_1;
  huart2.Init.Parity = UART_PARITY_NONE;
  huart2.Init.Mode = UART_MODE_TX_RX;
  huart2.Init.HwFlowCtl = UART_HWCONTROL_NONE;
  huart2.Init.OverSampling = UART_OVERSAMPLING_16;
  huart2.Init.OneBitSampling = UART_ONE_BIT_SAMPLE_DISABLE;
  huart2.AdvancedInit.AdvFeatureInit = UART_ADVFEATURE_NO_INIT;

  if (HAL_UART_Init(&huart2) != HAL_OK)
  {
    Error_Handler();
  }
}

static void MX_RTC_Init(void)
{
  hrtc.Instance = RTC;
  hrtc.Init.HourFormat = RTC_HOURFORMAT_24;
  hrtc.Init.AsynchPrediv = 127U;
  hrtc.Init.SynchPrediv = 255U;
  hrtc.Init.OutPut = RTC_OUTPUT_DISABLE;
  hrtc.Init.OutPutPolarity = RTC_OUTPUT_POLARITY_HIGH;
  hrtc.Init.OutPutType = RTC_OUTPUT_TYPE_OPENDRAIN;

  if (HAL_RTC_Init(&hrtc) != HAL_OK)
  {
    Error_Handler();
  }
}

/* USER CODE BEGIN 4 */

/* USER CODE END 4 */

/**
  * @brief  This function is executed in case of error occurrence.
  * @retval None
  */
void Error_Handler(void)
{
  /* USER CODE BEGIN Error_Handler_Debug */
  /* User can add his own implementation to report the HAL error return state */

  /* USER CODE END Error_Handler_Debug */
}

#ifdef  USE_FULL_ASSERT
/**
  * @brief  Reports the name of the source file and the source line number
  *         where the assert_param error has occurred.
  * @param  file: pointer to the source file name
  * @param  line: assert_param error line source number
  * @retval None
  */
void assert_failed(uint8_t *file, uint32_t line)
{ 
  /* USER CODE BEGIN 6 */
  /* User can add his own implementation to report the file name and line number,
     tex: printf("Wrong parameters value: file %s on line %d\r\n", file, line) */
  /* USER CODE END 6 */
}
#endif /* USE_FULL_ASSERT */

/************************ (C) COPYRIGHT STMicroelectronics *****END OF FILE****/