/*****************************************************************************
  �ļ�: main.c
  ����: Zhengyu https://gzwelink.taobao.com
  �汾: V1.0.0
  ʱ��: 20200401
	ƽ̨:MINI-STM32F103C8T6

*******************************************************************************/
#include "delay.h"
#include "sys.h"
#include "wizchip_conf.h"
#include "socket.h"
#include "w5500.h"
#include "stdio.h"

#define SOCK_TCPC             1   /*Socket �˿�ѡ�񣬿ɰ��Լ���ϰ�߶���*/

//	W5500_SCS 	--->	 STM32_GPIOB12							/*W5500��Ƭѡ�ܽ�*/
//	W5500_SCLK	--->	 STM32_GPIOB13							/*W5500��ʱ�ӹܽ�*/
//  W5500_MISO	--->	 STM32_GPIOB14							/*W5500��MISO�ܽ�*/
//	W5500_MOSI	--->	 STM32_GPIOB15							/*W5500��MOSI�ܽ�*/
//	W5500_RST   --->   STM32_GPIOA8								/*W5500��RESET�ܽ�*/
/* USER CODE END PM */

/* Private variables ---------------------------------------------------------*/

/* USER CODE BEGIN PV */

/* USER CODE END PV */

/* Private function prototypes -----------------------------------------------*/
void SystemClock_Config(void);
/* USER CODE BEGIN PFP */

/* USER CODE END PFP */

/* Private user code ---------------------------------------------------------*/
/* USER CODE BEGIN 0 */
uint8_t  remote_ip[4]={192,168,31,122};									/*Զ��IP��ַ*///������IP��ַ���������ڵ�IP��ַ
uint8_t  Gateway_ip[4]={192,168,31,1};										/*���ص�ַ*/
uint8_t  Board_ip[4]={192,168,31,16};										/*����IP��ַ*/ 

//////////////////////////////��������IP��ַ��������ȷ///////////////////////////////////////


uint16_t local_port=59234;	                    							/*���屾�ض˿�*///���Թ̶���8888��ʵ��ʱ����Ҫ��
uint16_t remote_port=59234;													/*Զ�˶˿ں�*/ //�������Ķ˿ںţ����Թ̶���8888��ʵ��ʱ����Ҫ��




uint8_t RevBuf[2048];	  //���ջ���	

uint8_t TEST_buff[] ="@Helmet,016,01,00,00,01*\n\r";  //���Ժ�������
uint16_t sLen = sizeof(TEST_buff); //�������ݳ��ȡ���ȡ���ȡ�


uint16_t Len,Net_Status; //�ֲ�������
uint8_t  phy_link_status = 1;   //PHY链路状态 1=连接 0=断开
uint32_t reconnect_delay = 0;   //重连延时计数
uint8_t  last_net_status = 0xFF;//上次网络状态（用于去重打印）

/* ---------------- 433发射配置 ---------------- */
/* 帧格式：[同步头] 0x5A 0x00 DEVICE_ID 0x55 （4字节）*/
/* 服务器下发AT指令修改设备号：AT=05 → DEVICE_ID=0x05 → 发射 0x5A 0x00 0x05 0x55 */
#define FRAME_HEAD     0x5A   /* 帧头固定值 */
#define FRAME_MID      0x00   /* 中间固定字节 */
#define FRAME_TAIL     0x55   /* 帧尾固定值 */
static uint8_t g_device_id = 0x01;   /* 当前发射设备号（运行时可修改）*/
static uint8_t g_tx_enabled = 0;      /* 发射使能：0=不发射, 1=发射中 */
static uint32_t g_tx_stop_ms = 0;     /* 发射停止时间 */
#define TX_DURATION_MS 5000          /* 发射持续时间（5秒）*/   
#define LED_ON()       GPIO_ResetBits(GPIOC, GPIO_Pin_13)
#define LED_OFF()      GPIO_SetBits(GPIOC, GPIO_Pin_13)
#define TX_HIGH()      GPIO_SetBits(GPIOA, GPIO_Pin_0)
#define TX_LOW()       GPIO_ResetBits(GPIOA, GPIO_Pin_0)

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

/* ---------------- 433发射GPIO初始化 ---------------- */
static void RF_TX_IO_Init(void)
{
    GPIO_InitTypeDef g;
    RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA | RCC_APB2Periph_GPIOC, ENABLE);
    g.GPIO_Mode = GPIO_Mode_Out_PP; g.GPIO_Speed = GPIO_Speed_50MHz;
    g.GPIO_Pin = GPIO_Pin_0; GPIO_Init(GPIOA, &g); TX_LOW();   /* DATA发射 */
    g.GPIO_Pin = GPIO_Pin_1; GPIO_Init(GPIOA, &g); GPIO_ResetBits(GPIOA, GPIO_Pin_1); /* 发射指示 */
    g.GPIO_Pin = GPIO_Pin_13; GPIO_Init(GPIOC, &g); LED_OFF(); /* PC13 LED */
}

/* ---------------- 发送协议 ---------------- */
static uint16_t blink_half_ms(uint8_t b)
{
    switch (b) { case 0x01: return 500; case 0x02: return 250; default: return 167; }
}
static void send_bit(uint8_t b)
{
    if (b) { TX_HIGH(); delay_ms(3); TX_LOW(); delay_ms(1); }   /* bit1: 高3 + 低1 ms */
    else   { TX_HIGH(); delay_ms(1); TX_LOW(); delay_ms(1); }   /* bit0: 高1 + 低1 ms */
}
static void send_u8(uint8_t byte)
{
    for (int8_t i = 7; i >= 0; i--) send_bit((byte >> i) & 0x01);
}
static void send_frame(uint8_t device_id)
{
    TX_HIGH(); delay_ms(10);   /* 同步头高 10ms */
    TX_LOW();  delay_ms(2);    /* 同步头低 2ms */
    send_u8(FRAME_HEAD);       /* 帧头 0x5A */
    send_u8(FRAME_MID);        /* 中间字节 0x00 */
    send_u8(device_id);        /* 设备号 */
    send_u8(FRAME_TAIL);       /* 帧尾 0x55 */
}

/* ---------------- AT指令解析 ---------------- */
/* 格式：AT=0xXX（十六进制），如 AT=0x05 → DEVICE_ID=0x05 */
static uint8_t hex2byte(uint8_t c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return 0;
}
static void parse_at_command(uint8_t *buf, uint16_t len)
{
    if (len >= 7 && buf[0] == 'A' && buf[1] == 'T' && buf[2] == '=' && buf[3] == '0' && buf[4] == 'x')
    {
        uint8_t new_id = (hex2byte(buf[5]) << 4) | hex2byte(buf[6]);
        g_device_id = new_id;
        g_tx_enabled = 1;
        g_tx_stop_ms = 0;
        char msg[64];
        int n = sprintf(msg, "[AT OK] DEVICE_ID=0x%02X (%d), TX START for %ds\r\n", 
                        g_device_id, g_device_id, TX_DURATION_MS/1000);
        msg[n] = '\0'; uart_puts(msg);
    }
}

void CheckPHYLink(void)
{
    uint8_t tmp;
    ctlwizchip(CW_GET_PHYLINK, (void*)&tmp);
    if(tmp != phy_link_status)
    {
        phy_link_status = tmp;
        char msg[64];
        int n;
        if(tmp == PHY_LINK_OFF)
        {
            close(SOCK_TCPC);
            reconnect_delay = 0;
            n = sprintf(msg, "[NET] PHY LINK OFF, reconnecting...\r\n");
        }
        else
        {
            close(SOCK_TCPC);
            socket(SOCK_TCPC, Sn_MR_TCP, local_port, Sn_MR_ND);
            n = sprintf(msg, "[NET] PHY LINK ON, socket reinit\r\n");
        }
        msg[n] = '\0'; uart_puts(msg);
    }
}

//SPI���ų�ʼ��
void GPIO_Config_Init(void)
{
///////////////SPI2  CS,RST���ų�ʼ��////////////////////////////////////////////
	GPIO_InitTypeDef  GPIO_InitStructure;

	RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA, ENABLE);	 //ʹ��PA�˿�ʱ��ʹ��
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOB, ENABLE);	 //ʹ��PB�˿�ʱ��ʹ��
	
	
	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_8;				 //PA4 �˿�����
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP; //�������
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;	//IO���ٶ�Ϊ50MHz
	GPIO_Init(GPIOA, &GPIO_InitStructure);					 //�����趨������ʼ��GPIOA8
	
	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_12;				 //PB12 �˿�����
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP; //�������
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;	//IO���ٶ�Ϊ50MHz
	GPIO_Init(GPIOB, &GPIO_InitStructure);					 //�����趨������ʼ��GPIOB12
	
	
	
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_AFIO, ENABLE);	 //AFʱ��ʹ��

///////////////SPI2���ų�ʼ��/////////////////////////////////////////////////
	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_13 | GPIO_Pin_15;
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_AF_PP;
	GPIO_Init(GPIOB, &GPIO_InitStructure);

	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_14;
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_IN_FLOATING;
	GPIO_Init(GPIOB, &GPIO_InitStructure);


	
}
void RCC_Configuration(void)
{
  /* PCLK2 = HCLK/2 */
  RCC_PCLK2Config(RCC_HCLK_Div2); 
  RCC_APB1PeriphClockCmd(RCC_APB1Periph_SPI2 , ENABLE);
 RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA|RCC_APB2Periph_GPIOB, ENABLE);

}
//SPI2���ó�ʼ��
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

//�������������ⲿ8M����72Mϵͳ��Ƶ��������void SetSysClock(void)������ѡ����Ƶ������
int main(void)
 {	
	delay_init();	    	//��ʱ������ʼ��,ͨ��Systick�ж�ʵ��1ms��ʱ����  
	GPIO_Config_Init();	//��ʼ��GPIO���ó��������
	RCC_Configuration();
	SPI_Config_init();
	W5500_ChipInit(); //оƬ��ʼ��
	
	USART1_Init();     //USART1 9600 8N1
	RF_TX_IO_Init();   //433发射GPIO初始化
	
	char msg[80];
	int n = sprintf(msg, "\r\n[TX Start] Frame: 0x%02X 0x%02X DEVICE=0x%02X 0x%02X TX_DISABLED\r\n",
					FRAME_HEAD, FRAME_MID, g_device_id, FRAME_TAIL);
	msg[n] = '\0'; uart_puts(msg);

	uint32_t tick_ms = 0;
	uint8_t  led_phase = 0;
	uint32_t next_blink = blink_half_ms(g_device_id);
	uint32_t next_tx    = 0;
	uint16_t TX_PERIOD  = 200;   /* 每 200ms 发 1 轮（4 帧相同）*/
	uint32_t next_net_tx = 0;    /* 以太网发送定时 */

	while(1)
	{
		delay_ms(1); tick_ms++;
		
		/* ---- 433发射超时检查 ---- */
		if (g_tx_enabled && g_tx_stop_ms != 0 && tick_ms >= g_tx_stop_ms) {
			g_tx_enabled = 0;
			n = sprintf(msg, "[TX STOP] timeout at %lums\r\n", tick_ms);
			msg[n] = '\0'; uart_puts(msg);
		}

		/* ---- 433发射：每800ms发4帧（需使能）---- */
		if (g_tx_enabled && tick_ms >= next_tx)
		{
			if (g_tx_stop_ms == 0) g_tx_stop_ms = tick_ms + TX_DURATION_MS;
			next_tx = tick_ms + TX_PERIOD;
			n = sprintf(msg, "[TX %lums] send 4x: 0x%02X 0x%02X 0x%02X 0x%02X\r\n",
						tick_ms, FRAME_HEAD, FRAME_MID, g_device_id, FRAME_TAIL);
			msg[n]='\0'; uart_puts(msg);

			for (uint8_t i=0;i<4;i++)
			{
				send_frame(g_device_id);
				GPIO_SetBits(GPIOA, GPIO_Pin_1); delay_ms(1); GPIO_ResetBits(GPIOA, GPIO_Pin_1);
				tick_ms++; delay_ms(30); tick_ms += 30;
			}
		}

		/* ---- PC13 LED闪烁（发射中快闪，待机慢闪）---- */
		if (tick_ms >= next_blink)
		{
			led_phase = !led_phase;
			if (led_phase) LED_ON(); else LED_OFF();
			next_blink = tick_ms + (g_tx_enabled ? 100 : 1000);
		}
		
		/* ---- 以太网处理 ---- */
		CheckPHYLink();
		
		if(phy_link_status == PHY_LINK_OFF)
		{
			if(tick_ms >= reconnect_delay + 3000)
			{
				reconnect_delay = tick_ms;
				socket(SOCK_TCPC, Sn_MR_TCP, local_port, Sn_MR_ND);
				n = sprintf(msg, "[NET] retry socket init...\r\n");
				msg[n] = '\0'; uart_puts(msg);
			}
		}
		else
		{
			Net_Status = getSn_SR(SOCK_TCPC);
			
			if(Net_Status != last_net_status)
			{
				last_net_status = Net_Status;
				switch(Net_Status)
				{
				case SOCK_CLOSED:
					n = sprintf(msg, "[NET] SOCK_CLOSED\r\n");
					break;
				case SOCK_INIT:
					n = sprintf(msg, "[NET] SOCK_INIT\r\n");
					break;
				case SOCK_ESTABLISHED:
					n = sprintf(msg, "[NET] SOCK_ESTABLISHED\r\n");
					break;
				case SOCK_CLOSE_WAIT:
					n = sprintf(msg, "[NET] SOCK_CLOSE_WAIT\r\n");
					break;
				case SOCK_TIME_WAIT:
					n = sprintf(msg, "[NET] SOCK_TIME_WAIT\r\n");
					break;
				case SOCK_FIN_WAIT:
					n = sprintf(msg, "[NET] SOCK_FIN_WAIT\r\n");
					break;
				default:
					n = sprintf(msg, "[NET] unknown status=%d\r\n", Net_Status);
					break;
				}
				msg[n] = '\0'; uart_puts(msg);
			}
			
			switch(Net_Status)                  /*��ȡsocket��״̬*/
			{
			case SOCK_CLOSED:                   /*socket���ڹر�״̬*/
				socket(SOCK_TCPC,Sn_MR_TCP,local_port,Sn_MR_ND);
				n = sprintf(msg, "[NET] socket() called\r\n");
				msg[n] = '\0'; uart_puts(msg);
				break;
			case SOCK_INIT:                      /*socket���ڳ�ʼ��״̬*/
				connect(SOCK_TCPC,remote_ip,remote_port);/*socket���ӷ�����*/
				break;
			case SOCK_ESTABLISHED:               /*socket�������ӽ���״̬*/
				if(getSn_IR(SOCK_TCPC) & Sn_IR_CON) 
				{
					setSn_IR(SOCK_TCPC, Sn_IR_CON);      /*��������жϱ�־λ*/
				}
				Len=getSn_RX_RSR(SOCK_TCPC);            /*��ȡ���յ����ݳ���*/
				if(Len>0)  //���յ�����
				{
					recv(SOCK_TCPC,RevBuf,Len);     /*��������Server������*/					
					send(SOCK_TCPC,RevBuf,Len);    //���յ������ݷ��ظ�������
					parse_at_command(RevBuf, Len);   //解析AT指令修改设备号
					next_net_tx = tick_ms + 1000;   //收到数据后10秒再发
				}else if(tick_ms >= next_net_tx)
				{
					send(SOCK_TCPC,TEST_buff,sLen);    //����Ĭ�ϵ�����
					next_net_tx = tick_ms + 10000;            //下次发送时间(10秒)
				}
				break;
			case SOCK_CLOSE_WAIT:        /*socket���ڵȴ��ر�״̬*/
				close(SOCK_TCPC);
				break;
			case SOCK_TIME_WAIT:         /*socket���ڵȴ�ر�״̬*/
				close(SOCK_TCPC);
				break;
			case SOCK_FIN_WAIT:          /*socket���ڹر�ȴ�״̬*/
				close(SOCK_TCPC);
				break;
			}
		}

	}
 }
