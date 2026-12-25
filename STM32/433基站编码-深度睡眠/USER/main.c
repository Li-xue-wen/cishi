/*****************************************************************************
  ??: main.c
  ??: Zhengyu https://gzwelink.taobao.com
  ??: V1.0.7  (???????????????)
  ??: MINI-STM32F103C8T6
  ??: ????????? W5500 ??????,??????
*******************************************************************************/
#include "delay.h"
#include "sys.h"
#include "wizchip_conf.h"
#include "socket.h"
#include "w5500.h"
#include "stdio.h"
#include "string.h"

#define SOCK_TCPC             1

//	W5500_SCS 	--->	 STM32_GPIOB12
//	W5500_SCLK	--->	 STM32_GPIOB13
//  W5500_MISO	--->	 STM32_GPIOB14
//	W5500_MOSI	--->	 STM32_GPIOB15
//	W5500_RST   --->   STM32_GPIOA8

/* =================== ??????? =================== */
#define MAX_DEVICE_LIST  64
static uint8_t g_device_list[MAX_DEVICE_LIST];
static uint8_t g_device_count = 0;
static uint8_t g_current_index = 0;

/* =================== ???? =================== */
uint8_t  remote_ip[4]={192,168,31,206};
uint8_t  Gateway_ip[4]={192,168,31,1};
uint8_t  Board_ip[4]={192,168,31,5};
uint8_t  subnet_mask[4]={255,255,255,0};   // ? ??????

uint16_t local_port=59234;
uint16_t remote_port=59234;

uint8_t RevBuf[2048];
uint8_t TEST_buff[] ="@Helmet,05,01,00,00,01*\n\r";
uint16_t sLen = sizeof(TEST_buff);

uint16_t Len,Net_Status;
uint8_t  phy_link_status = 1;
uint32_t reconnect_delay = 0;
uint8_t  last_net_status = 0xFF;

/* ? ?? socket ???????? */
uint32_t next_socket_retry = 0;
const uint32_t SOCKET_RETRY_INTERVAL = 1000; // 1?

/* ---------------- 433???? ---------------- */
#define FRAME_HEAD     0x5A
#define FRAME_MID      0x00
#define FRAME_TAIL     0x55
#define FRAME_SLEEP_HEAD 0xFF
static uint8_t g_tx_enabled = 0;
static uint32_t g_tx_stop_ms = 0;
static uint8_t g_sleep_tx_enabled = 0;
static uint16_t g_sleep_minutes = 0;
#define LED_ON()       GPIO_ResetBits(GPIOC, GPIO_Pin_13)
#define LED_OFF()      GPIO_SetBits(GPIOC, GPIO_Pin_13)
#define TX_HIGH()      GPIO_SetBits(GPIOA, GPIO_Pin_0)
#define TX_LOW()       GPIO_ResetBits(GPIOA, GPIO_Pin_0)

#define TX_REPEAT_COUNT    4
#define TX_INTER_FRAME_MS  20
#define TX_PER_SECOND      5
#define TX_DEVICE_MS       3000

/* ---------------- USART1 9600 8N1 ---------------- */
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

/* ---------------- 433??GPIO??? ---------------- */
static void RF_TX_IO_Init(void)
{
    GPIO_InitTypeDef g;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_GPIOC, ENABLE);
    g.GPIO_Mode = GPIO_Mode_Out_PP; g.GPIO_Speed = GPIO_Speed_50MHz;
    g.GPIO_Pin = GPIO_Pin_0; GPIO_Init(GPIOA, &g); TX_LOW();
    g.GPIO_Pin = GPIO_Pin_1; GPIO_Init(GPIOA, &g); GPIO_ResetBits(GPIOA, GPIO_Pin_1);
    g.GPIO_Pin = GPIO_Pin_13; GPIO_Init(GPIOC, &g); LED_OFF();
}

/* ---------------- ???? ---------------- */
static void send_bit(uint8_t b)
{
    if (b) { TX_HIGH(); delay_ms(3); TX_LOW(); delay_ms(1); }
    else   { TX_HIGH(); delay_ms(1); TX_LOW(); delay_ms(1); }
}
static void send_u8(uint8_t byte)
{
    for (int8_t i = 7; i >= 0; i--) send_bit((byte >> i) & 0x01);
}
static void send_frame(uint8_t device_id)
{
    uint8_t chk = (FRAME_HEAD + FRAME_MID + device_id) & 0xFF;
    TX_HIGH(); delay_ms(10);
    TX_LOW();  delay_ms(2);
    send_u8(FRAME_HEAD);
    send_u8(FRAME_MID);
    send_u8(device_id);
    send_u8(chk);
    send_u8(FRAME_TAIL);
}

static void send_sleep_frame(uint16_t minutes)
{
    uint8_t high = (minutes >> 8) & 0xFF;
    uint8_t low  = minutes & 0xFF;
    uint8_t chk = (FRAME_SLEEP_HEAD + high + low) & 0xFF;
    TX_HIGH(); delay_ms(10);
    TX_LOW();  delay_ms(2);
    send_u8(FRAME_SLEEP_HEAD);
    send_u8(high);
    send_u8(low);
    send_u8(chk);
    send_u8(FRAME_TAIL);
}

/* ---------------- AT???? ---------------- */
static uint8_t hex2byte(uint8_t c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return 0;
}

static void parse_at_command(uint8_t *buf, uint16_t len)
{
    uart_puts("[RAW] ");
    for (uint16_t i = 0; i < len && i < 64; i++) {
        uart_putc(buf[i]);
    }
    uart_puts("\r\n");

    if (len < 3 || buf[0] != 'A' || buf[1] != 'T') {
        uart_puts("[AT ERR] invalid prefix\r\n");
        return;
    }

    /* ---- SLEEP 指令: AT+SLEEP=N ---- */
    if (len >= 10 && buf[2] == '+' && memcmp(buf + 3, "SLEEP=", 6) == 0) {
        uint16_t minutes = 0;
        uint8_t valid = 1;
        uint8_t found_digit = 0;
        for (uint16_t i = 9; i < len; i++) {
            if (buf[i] >= '0' && buf[i] <= '9') {
                minutes = minutes * 10 + (buf[i] - '0');
                found_digit = 1;
            } else if (buf[i] == '\r' || buf[i] == '\n' || buf[i] == ' ') {
                break;
            } else {
                valid = 0;
                break;
            }
        }
        if (valid && found_digit && minutes > 0) {
            g_sleep_minutes = minutes;
            g_sleep_tx_enabled = 1;
            g_tx_enabled = 0;
            g_tx_stop_ms = 0;
            memset(g_device_list, 0, MAX_DEVICE_LIST);
            g_device_count = 0;
            char msg[64];
            int n = sprintf(msg, "[SLEEP] min=%u, frame: FF %02X %02X 55\r\n",
                            minutes, (minutes >> 8) & 0xFF, minutes & 0xFF);
            msg[n] = '\0'; uart_puts(msg);
        } else {
            uart_puts("[AT ERR] invalid SLEEP value\r\n");
        }
        return;
    }

    if (buf[2] != '=') {
        uart_puts("[AT ERR] unknown command\r\n");
        return;
    }

    memset(g_device_list, 0, MAX_DEVICE_LIST);
    g_device_count = 0;
    g_current_index = 0;
    g_tx_enabled = 0;
    g_sleep_tx_enabled = 0;

    uint8_t count = 0;
    uint16_t i = 3;
    while (i < len && count < MAX_DEVICE_LIST)
    {
        while (i < len && (buf[i] == ' ' || buf[i] == '\t' || buf[i] == ',' || buf[i] == ';')) {
            i++;
        }
        if (i >= len) break;

        if (buf[i] == '0' && (buf[i+1] == 'x' || buf[i+1] == 'X')) {
            i += 2;
            if (i + 1 < len) {
                uint8_t high = hex2byte(buf[i]);
                i++;
                uint8_t low = hex2byte(buf[i]);
                i++;
                g_device_list[count++] = (high << 4) | low;
            }
        } else {
            i++;
        }
    }

    if (count > 0) {
        g_device_count = count;
        g_current_index = 0;
        g_tx_enabled = 1;
        g_tx_stop_ms = 0;
        char msg[80];
        int n = sprintf(msg, "[AT OK] %d devices: ", count);
        msg[n] = '\0'; uart_puts(msg);
        for (int j = 0; j < count; j++) {
            char tmp[8];
            int m = sprintf(tmp, "0x%02X ", g_device_list[j]);
            tmp[m] = '\0'; uart_puts(tmp);
        }
        uart_puts("\r\n");
    } else {
        memset(g_device_list, 0, MAX_DEVICE_LIST);
        g_device_count = 0;
        g_current_index = 0;
        g_tx_enabled = 0;
        uart_puts("[AT ERR] no valid device ID found, TX stopped\r\n");
    }
}

/* ---------------- ????(?????) ---------------- */
void CheckPHYLink(void)
{
    static uint8_t prev_link = 0xFF;  // ?????????
    uint8_t tmp;
    ctlwizchip(CW_GET_PHYLINK, (void*)&tmp);
    
    if(tmp == prev_link) return; // ????
    prev_link = tmp;
    
    if(tmp == PHY_LINK_OFF)
    {
        // ????
        phy_link_status = PHY_LINK_OFF;
        close(SOCK_TCPC);
        uart_puts("[NET] PHY LINK OFF\r\n");
    }
    else // PHY_LINK_ON
    {
        // ? ????:???? W5500 ?????? ?
        phy_link_status = PHY_LINK_ON;
        uart_puts("[NET] PHY LINK ON, reinitializing W5500...\r\n");
        
        // 1. ???? (PA8 ?????)
        GPIO_ResetBits(GPIOA, GPIO_Pin_8);
        delay_ms(10);
        GPIO_SetBits(GPIOA, GPIO_Pin_8);
        delay_ms(100);
        
        // 2. ????? W5500 ??
        W5500_ChipInit();
        
        // 3. ????????
        setSIPR(Board_ip);
        setGAR(Gateway_ip);
        setSUBR(subnet_mask);
        
        // 4. ???????? socket
        close(SOCK_TCPC);
        
        // 5. ???????,??????????
        next_socket_retry = 0;
        
        uart_puts("[NET] W5500 reinit done, will reconnect\r\n");
    }
}

/* ---------------- GPIO ?? ---------------- */
void GPIO_Config_Init(void)
{
    GPIO_InitTypeDef  GPIO_InitStructure;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA, ENABLE);
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOB, ENABLE);
    
    // W5500 RST (PA8) ??
    GPIO_InitStructure.GPIO_Pin = GPIO_Pin_8;
    GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP;
    GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;
    GPIO_Init(GPIOA, &GPIO_InitStructure);
    GPIO_SetBits(GPIOA, GPIO_Pin_8); // ?????
    
    // W5500 CS (PB12) ??
    GPIO_InitStructure.GPIO_Pin = GPIO_Pin_12;
    GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP;
    GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;
    GPIO_Init(GPIOB, &GPIO_InitStructure);
    GPIO_SetBits(GPIOB, GPIO_Pin_12);
    
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_AFIO, ENABLE);
    
    // SPI2 ??
    GPIO_InitStructure.GPIO_Pin = GPIO_Pin_13 | GPIO_Pin_15;
    GPIO_InitStructure.GPIO_Mode = GPIO_Mode_AF_PP;
    GPIO_Init(GPIOB, &GPIO_InitStructure);
    
    GPIO_InitStructure.GPIO_Pin = GPIO_Pin_14;
    GPIO_InitStructure.GPIO_Mode = GPIO_Mode_IN_FLOATING;
    GPIO_Init(GPIOB, &GPIO_InitStructure);
}

void RCC_Configuration(void)
{
    RCC_PCLK2Config(RCC_HCLK_Div2);
    RCC_APB1PeriphClockCmd(RCC_APB1Periph_SPI2, ENABLE);
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_GPIOB, ENABLE);
}

void SPI_Config_init(void)
{
    SPI_InitTypeDef   SPI_InitStructure;
    SPI_InitStructure.SPI_Direction = SPI_Direction_2Lines_FullDuplex;
    SPI_InitStructure.SPI_Mode = SPI_Mode_Master;
    SPI_InitStructure.SPI_DataSize = SPI_DataSize_8b;
    SPI_InitStructure.SPI_CPOL = SPI_CPOL_Low;
    SPI_InitStructure.SPI_CPHA = SPI_CPHA_1Edge;
    SPI_InitStructure.SPI_NSS = SPI_NSS_Soft;
    SPI_InitStructure.SPI_BaudRatePrescaler = SPI_BaudRatePrescaler_4;
    SPI_InitStructure.SPI_FirstBit = SPI_FirstBit_MSB;
    SPI_InitStructure.SPI_CRCPolynomial = 7;
    SPI_Init(SPI2, &SPI_InitStructure);
    SPI_Cmd(SPI2, ENABLE);
}

int main(void)
{
    delay_init();
    GPIO_Config_Init();
    RCC_Configuration();
    SPI_Config_init();
    W5500_ChipInit();
    
    // ??????
    setSIPR(Board_ip);
    setGAR(Gateway_ip);
    setSUBR(subnet_mask);
    
    USART1_Init();
    RF_TX_IO_Init();
    
    char msg[80];
    int n = sprintf(msg, "\r\n[TX Start] Frame: 0x%02X 0x%02X 0x%02X 0x%02X\r\n",
                    FRAME_HEAD, FRAME_MID, 0x00, FRAME_TAIL);
    msg[n] = '\0'; uart_puts(msg);
    
    uint32_t tick_ms = 0;
    uint8_t  led_phase = 0;
    uint32_t next_blink = 1000;
    uint32_t next_tx    = 0;
    uint16_t TX_PERIOD  = (uint16_t)(1000 / TX_PER_SECOND);
    uint32_t next_net_tx = 0;
    
    // ???????
    next_socket_retry = 0;

    while(1)
    {
        delay_ms(1); tick_ms++;
        
        /* ---- 433?? ---- */
        if (g_tx_enabled && tick_ms >= next_tx)
        {
            if (g_tx_stop_ms == 0) {
                g_tx_stop_ms = tick_ms + TX_DEVICE_MS;
                n = sprintf(msg, "[TX] device duration=%lums, %d times/sec\r\n", 
                            TX_DEVICE_MS, TX_PER_SECOND);
                msg[n] = '\0'; uart_puts(msg);
            }
            next_tx = tick_ms + TX_PERIOD;
            
            if (g_device_count == 0) {
                g_tx_enabled = 0;
                uart_puts("[TX] list empty, stopped\r\n");
            } else {
                uint8_t dev_id = g_device_list[g_current_index];
                
                for (uint8_t i=0; i<TX_REPEAT_COUNT; i++) {
                    send_frame(dev_id);
                    GPIO_SetBits(GPIOA, GPIO_Pin_1); delay_ms(1);
                    GPIO_ResetBits(GPIOA, GPIO_Pin_1);
                    tick_ms++; delay_ms(TX_INTER_FRAME_MS); tick_ms += TX_INTER_FRAME_MS;
                }
                
                if (tick_ms >= g_tx_stop_ms) {
                    g_current_index++;
                    if (g_current_index >= g_device_count) {
                        g_tx_enabled = 0;
                        g_tx_stop_ms = 0;
                        n = sprintf(msg, "[TX] all %d devices sent, stopped\r\n", g_device_count);
                        msg[n] = '\0'; uart_puts(msg);
                    } else {
                        g_tx_stop_ms = tick_ms + TX_DEVICE_MS;
                    }
                }
            }
        }
        else if (g_sleep_tx_enabled && tick_ms >= next_tx)
        {
            if (g_tx_stop_ms == 0) {
                g_tx_stop_ms = tick_ms + TX_DEVICE_MS;
                n = sprintf(msg, "[SLEEP] min=%u, duration=%lums, %d times/sec\r\n",
                            g_sleep_minutes, TX_DEVICE_MS, TX_PER_SECOND);
                msg[n] = '\0'; uart_puts(msg);
            }
            next_tx = tick_ms + TX_PERIOD;

            for (uint8_t i=0; i<TX_REPEAT_COUNT; i++) {
                send_sleep_frame(g_sleep_minutes);
                GPIO_SetBits(GPIOA, GPIO_Pin_1); delay_ms(1);
                GPIO_ResetBits(GPIOA, GPIO_Pin_1);
                if (i + 1 < TX_REPEAT_COUNT) {
                    tick_ms++; delay_ms(TX_INTER_FRAME_MS); tick_ms += TX_INTER_FRAME_MS;
                }
            }

            if (tick_ms >= g_tx_stop_ms) {
                g_sleep_tx_enabled = 0;
                g_tx_stop_ms = 0;
                n = sprintf(msg, "[SLEEP] frame sent %u min, stopped\r\n", g_sleep_minutes);
                msg[n] = '\0'; uart_puts(msg);
            }
        }
        
        /* ---- LED?? ---- */
        if (tick_ms >= next_blink)
        {
            led_phase = !led_phase;
            if (led_phase) LED_ON(); else LED_OFF();
            next_blink = tick_ms + ((g_tx_enabled || g_sleep_tx_enabled) ? 100 : 1000);
        }
        
        /* ---- ????? ---- */
        CheckPHYLink();  // ?????????
        
        if(phy_link_status == PHY_LINK_OFF)
        {
            // ????,?? socket ??????
            if (Net_Status != SOCK_CLOSED) {
                close(SOCK_TCPC);
            }
        }
        else
        {
            /* ---- 发射433期间跳过网络收发，避免TCP超时断开 ---- */
            if (g_tx_enabled || g_sleep_tx_enabled) {
                /* 仅保持PHY监测，不处理数据 */
                Net_Status = getSn_SR(SOCK_TCPC);
                continue;
            }

            // 正常网络处理
            Net_Status = getSn_SR(SOCK_TCPC);
            if(Net_Status != last_net_status)
            {
                last_net_status = Net_Status;
                switch(Net_Status)
                {
                case SOCK_CLOSED:   uart_puts("[NET] SOCK_CLOSED\r\n"); break;
                case SOCK_INIT:     uart_puts("[NET] SOCK_INIT\r\n"); break;
                case SOCK_ESTABLISHED: uart_puts("[NET] SOCK_ESTABLISHED\r\n"); break;
                case SOCK_CLOSE_WAIT: uart_puts("[NET] SOCK_CLOSE_WAIT\r\n"); break;
                case SOCK_TIME_WAIT: uart_puts("[NET] SOCK_TIME_WAIT\r\n"); break;
                case SOCK_FIN_WAIT: uart_puts("[NET] SOCK_FIN_WAIT\r\n"); break;
                default: break;
                }
            }
            
            switch(Net_Status)
            {
            case SOCK_CLOSED:
                if (tick_ms >= next_socket_retry) {
                    next_socket_retry = tick_ms + SOCKET_RETRY_INTERVAL;
                    socket(SOCK_TCPC, Sn_MR_TCP, local_port, Sn_MR_ND);
                    uart_puts("[NET] socket() called\r\n");
                }
                break;
            case SOCK_INIT:
                connect(SOCK_TCPC, remote_ip, remote_port);
                break;
            case SOCK_ESTABLISHED:
                if(getSn_IR(SOCK_TCPC) & Sn_IR_CON)
                    setSn_IR(SOCK_TCPC, Sn_IR_CON);
                Len = getSn_RX_RSR(SOCK_TCPC);
                if(Len > 0)
                {
                    recv(SOCK_TCPC, RevBuf, Len);
                    parse_at_command(RevBuf, Len);
                }
                else if(tick_ms >= next_net_tx)
                {
                    send(SOCK_TCPC, TEST_buff, sLen);
                    next_net_tx = tick_ms + 10000;
                }
                break;
            case SOCK_CLOSE_WAIT:
            case SOCK_TIME_WAIT:
            case SOCK_FIN_WAIT:
                close(SOCK_TCPC);
                break;
            }
        }
    }
}
