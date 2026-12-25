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
#define MY_DEVICE_ID         0x02
#define LED_KEEP_MS          5000

#define LED_ON()   HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_SET)
#define LED_OFF()  HAL_GPIO_WritePin(GPIOC, GPIO_PIN_13, GPIO_PIN_RESET)

#define LED1_ON()   HAL_GPIO_WritePin(GPIOA, GPIO_PIN_5, GPIO_PIN_RESET)
#define LED1_OFF()  HAL_GPIO_WritePin(GPIOA, GPIO_PIN_5, GPIO_PIN_SET)

#define B_ON()   HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_RESET)
#define B_OFF()  HAL_GPIO_WritePin(GPIOB, GPIO_PIN_12, GPIO_PIN_SET)

#define read_data() HAL_GPIO_ReadPin(GPIOA, GPIO_PIN_0)

void SystemClock_Config(void);

int main(void)
{
  HAL_Init();
  SystemClock_Config();
  MX_GPIO_Init();
  MX_USART2_UART_Init();

  LED_OFF();
  char msg[64];
  int n = sprintf(msg, "\r\n=== 433 RX Start ID=0x%02X ===\r\n", MY_DEVICE_ID);
  msg[n] = '\0'; printf("%s", msg);

  // ???????
  uint32_t led_timeout = 0;
  uint32_t next_hb = 5000; // 5??????

  enum { S_WAIT_H, S_WAIT_L, S_GET_HEAD, S_GET_MID, S_GET_DEVID, S_GET_TAIL } state = S_WAIT_H;
  uint32_t edge_tick = 0;
  uint8_t  last_lvl = 0;
  uint8_t  bit_cnt = 0;
  uint8_t  rx_head = 0, rx_mid = 0, rx_devid = 0, rx_tail = 0;

  while (1)
  {
    // ?????????(????)
    uint32_t tick_ms = HAL_GetTick();

    // 1. LED ????
    if (led_timeout > 0) {
      if (tick_ms >= led_timeout) {
        led_timeout = 0;
        LED_OFF();
		LED1_OFF();
		B_OFF();
        // ??????,????????
        // printf("[LED OFF] %lums\r\n", tick_ms);
      }
    }

    // 2. ???????(??)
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
                  // ??????,?????????
                  // printf("[ERR] HEAD=0x%02X\r\n", rx_head);
                  state = S_WAIT_H;
                }
              } else if (state == S_GET_MID) {
                if (rx_mid == FRAME_MID) {
                  state = S_GET_DEVID; bit_cnt = 0; rx_devid = 0;
                } else {
                  state = S_WAIT_H;
                }
              } else if (state == S_GET_DEVID) {
                state = S_GET_TAIL; bit_cnt = 0; rx_tail = 0;
              } else { // S_GET_TAIL
                state = S_WAIT_H;
                if (rx_tail == FRAME_TAIL) {
                  // ???????????,????????
                  if (rx_devid == MY_DEVICE_ID) {
                    printf("[%lums] MATCH! ID=0x%02X -> LED ON\r\n", tick_ms, rx_devid);
                    LED_ON();
					LED1_ON();
					B_ON();
                    led_timeout = tick_ms + LED_KEEP_MS;
                  } else {
                    // ???ID??????,??????????????
                    // printf("[%lums] Skip ID=0x%02X\r\n", tick_ms, rx_devid);
                  }
                }
              }
            }
          }
          break;
      }
    }

    // 3. ??????
    if (state != S_WAIT_H && (tick_ms - edge_tick) > 100) {
      state = S_WAIT_H;
    }

    // 4. ????(????? tick_ms)
    if (tick_ms >= next_hb) {
      next_hb = tick_ms + 5000;
      printf("[HB %lums] LED=%s\r\n", tick_ms, (led_timeout > 0) ? "ON" : "OFF");
    }

    // ??:????? HAL_Delay(1),?? while ??????,? tick_ms ??????
    // ???? CPU ?????????,?????????????????
    // ??? 1ms ???? CPU,????????????
    // HAL_Delay(1); 
  }
}

/**
  * @brief System Clock Configuration (?? HSI + PLL ?? 32MHz)
  * @retval None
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

  /* ???? Systick(????) */
  HAL_SYSTICK_Config(HAL_RCC_GetHCLKFreq() / 1000);
  HAL_SYSTICK_CLKSourceConfig(SYSTICK_CLKSOURCE_HCLK);
  HAL_NVIC_SetPriority(SysTick_IRQn, 0, 0);
}

void Error_Handler(void) { while(1); }

#ifdef USE_FULL_ASSERT
void assert_failed(uint8_t *file, uint32_t line) {}
#endif
	
	
