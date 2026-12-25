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
#include "string.h"
#include "Serial.h"
#include "LED.h"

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
uint8_t  remote_ip[4]={192,168,31,203};									/*Զ��IP��ַ*///������IP��ַ���������ڵ�IP��ַ
uint8_t  Gateway_ip[4]={192,168,31,1};										/*���ص�ַ*/
uint8_t  Board_ip[4]={192,168,31,16};										/*����IP��ַ*/ 
uint8_t  subnet_mask[4]={255,255,255,0};									/*子网掩码*/ 

//////////////////////////////��������IP��ַ��������ȷ///////////////////////////////////////

uint16_t local_port=59234;	                    							/*���屾�ض˿�*///���Թ̶���8888��ʵ��ʱ����Ҫ��
uint16_t remote_port=59234;													/*Զ�˶˿ں�*/ //�������Ķ˿ںţ����Թ̶���8888��ʵ��ʱ����Ҫ��




uint8_t RevBuf[8192];	  //接收缓冲区	

uint8_t TEST_buff[] ="@Helmet,09,01,00,00,01*\n\r";  //���Ժ�������
uint16_t sLen = sizeof(TEST_buff); //�������ݳ��ȡ���ȡ���ȡ�


uint16_t Len,Net_Status; //网络状态变量
uint32_t last_send_time = 0; //心跳发送时间戳
uint32_t led_toggle_time = 0; //LED闪烁时间戳
uint32_t reconnect_delay = 0; //重连延时计数
uint8_t phy_link_status = 1; //PHY链路状态 1=连接 0=断开
uint8_t send_fail_count = 0; //连续发送失败计数
#define MAX_SEND_FAIL 3 //最大连续发送失败次数

uint8_t BLE_InitFlag = 0; //BLE模式初始化标志
uint32_t BLE_InitTime = 0; //BLE初始化时间戳
uint32_t BLE_ScanTime = 0; //BLE扫描时间戳

#define MAX_BLE_DEVICES 100
#define UPLOAD_BUF_SIZE 8192

typedef struct {
    char mac[13];
    char rssi[6];
} BLE_Device;

BLE_Device ble_devices[MAX_BLE_DEVICES];
uint8_t ble_device_count = 0;

void ParseBLEData(uint8_t *buf, uint16_t len)
{
    ble_device_count = 0;
    char *ptr = (char *)buf;
    char *end = (char *)buf + len;
    
    while(ptr < end && ble_device_count < MAX_BLE_DEVICES)
    {
        char *device_start = strstr(ptr, "Devices Found:");
        if(device_start == NULL) break;
        
        char *next_device = strstr(device_start + 14, "Devices Found:");
        char *block_end = (next_device != NULL) ? next_device : end;
        
        char *mac_start = strstr(device_start, "MAC:");
        char *rssi_start = strstr(device_start, "rssi:");
        
        if(mac_start && rssi_start && mac_start < rssi_start && rssi_start < block_end)
        {
            mac_start += 4;
            rssi_start += 5;
            
            int i = 0;
            while(i < 12 && mac_start[i] != '\n' && mac_start[i] != '\r' && mac_start[i] != '\0')
            {
                ble_devices[ble_device_count].mac[i] = mac_start[i];
                i++;
            }
            ble_devices[ble_device_count].mac[i] = '\0';
            
            i = 0;
            while(i < 5 && rssi_start[i] != '\n' && rssi_start[i] != '\r' && rssi_start[i] != '\0')
            {
                ble_devices[ble_device_count].rssi[i] = rssi_start[i];
                i++;
            }
            ble_devices[ble_device_count].rssi[i] = '\0';
            
            ble_device_count++;
        }
        
        ptr = block_end;
    }
}

#define BLE_BATCH_SIZE 50

uint16_t BuildUploadPacket(uint8_t *buf, uint16_t max_len, uint8_t start_idx, uint8_t count)
{
    uint16_t pos = 0;
    pos += sprintf((char *)buf + pos,"@Helmet,09,05");
    
    for(uint8_t i = start_idx; i < start_idx + count && i < ble_device_count; i++)
    {
        if(pos + strlen(ble_devices[i].mac) + strlen(ble_devices[i].rssi) + 4 < max_len)
        {
            pos += sprintf((char *)buf + pos, ",%s,%s", ble_devices[i].mac, ble_devices[i].rssi);
        }
        else
        {
            break;
        }
    }
    
    pos += sprintf((char *)buf + pos, "*\n\r");
    return pos;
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

void CheckPHYLink(void)
{
    static uint8_t prev_link = 0xFF;
    uint8_t tmp;
    ctlwizchip(CW_GET_PHYLINK, (void*)&tmp);
    
    if(tmp == prev_link) return;
    prev_link = tmp;
    
    if(tmp == PHY_LINK_OFF)
    {
        phy_link_status = PHY_LINK_OFF;
        close(SOCK_TCPC);
        reconnect_delay = millis();
        Serial_SendString("[NET] PHY LINK OFF\r\n");
    }
    else
    {
        phy_link_status = PHY_LINK_ON;
        Serial_SendString("[NET] PHY LINK ON, reinitializing W5500...\r\n");
        
        GPIO_ResetBits(GPIOA, GPIO_Pin_8);
        delay_ms(10);
        GPIO_SetBits(GPIOA, GPIO_Pin_8);
        delay_ms(100);
        
        W5500_ChipInit();
        
        setSIPR(Board_ip);
        setGAR(Gateway_ip);
        setSUBR(subnet_mask);
        
        close(SOCK_TCPC);
        
        Serial_SendString("[NET] W5500 reinit done, will reconnect\r\n");
    }
}

//�������������ⲿ8M����72Mϵͳ��Ƶ��������void SetSysClock(void)������ѡ����Ƶ������
int main(void)
 {	
	delay_init();	    	//��ʱ������ʼ��,ͨ��Systick�ж�ʵ��1ms��ʱ����  
	GPIO_Config_Init();	//��ʼ��GPIO���ó��������
	RCC_Configuration();
	SPI_Config_init();
	W5500_ChipInit(); //芯片初始化
	Serial_Init();   	//串口初始化
	LED_Init();      	//LED初始化
	
	delay_ms(1000);  //上电1秒后
	Serial_SendString("AT+BLEMODE=1\r\n");  //设置BLE主机模式
	BLE_InitFlag = 1;
	BLE_ScanTime = millis() - 5000;  //5秒后首次扫描

	while(1)
	{
		CheckPHYLink();
		
		if(phy_link_status == PHY_LINK_OFF)
		{
			if((uint32_t)(millis() - reconnect_delay) >= 3000)
			{
				reconnect_delay = millis();
				socket(SOCK_TCPC, Sn_MR_TCP, local_port, Sn_MR_ND);
			}
			continue;
		}
		
		if(BLE_InitFlag == 1)  //BLE模式已初始化
        {
            if((uint32_t)(millis() - BLE_ScanTime) >= 10000)  //每30秒扫描一次
            {
                Serial_SendString("AT+BLESCAN\r\n");  //发送扫描指令
                BLE_ScanTime = millis();
            }
        }
		
		Net_Status = getSn_SR(SOCK_TCPC);
		
    switch(Net_Status)                  /*获取socket状态*/
    {
    case SOCK_CLOSED:                   /*socket处于关闭状态*/
				socket(SOCK_TCPC,Sn_MR_TCP,local_port,Sn_MR_ND);
        break;
    case SOCK_INIT:                      /*socket处于初始化状态*/
				connect(SOCK_TCPC,remote_ip,remote_port);/*socket连接到服务器*/
        break;
    case SOCK_ESTABLISHED:               /*socket连接成功状态*/
        if(getSn_IR(SOCK_TCPC) & Sn_IR_CON) 
        {
            setSn_IR(SOCK_TCPC, Sn_IR_CON);      /*清除连接中断标志位*/
            send_fail_count = 0;                 /*重置发送失败计数*/
            Serial_SendString("[NET] Connected\r\n");
        }
        
        Serial_CheckTimeout();
        if(Serial_RxFlag == 1)  //串口收到数据
        {
            uint16_t rx_len = Serial_GetRxCount();
            if(rx_len > 0 && rx_len <= sizeof(RevBuf))
            {
                Serial_ReadData(RevBuf, rx_len);
                if(strstr((char *)RevBuf, "Devices Found:") != NULL)
                {
                    ParseBLEData(RevBuf, rx_len);
                    if(ble_device_count <= BLE_BATCH_SIZE)
                    {
                        uint16_t upload_len = BuildUploadPacket(RevBuf, sizeof(RevBuf), 0, ble_device_count);
                        uint16_t sent_len = send(SOCK_TCPC, RevBuf, upload_len);
                        if(sent_len > 0)
                        {
                            send_fail_count = 0;
                        }
                        else
                        {
                            send_fail_count++;
                            if(send_fail_count >= MAX_SEND_FAIL)
                            {
                                Serial_SendString("[NET] Send failed, closing...\r\n");
                                close(SOCK_TCPC);
                                send_fail_count = 0;
                            }
                        }
                    }
                    else
                    {
                        uint16_t upload_len = BuildUploadPacket(RevBuf, sizeof(RevBuf), 0, BLE_BATCH_SIZE);
                        uint16_t sent_len = send(SOCK_TCPC, RevBuf, upload_len);
                        if(sent_len > 0)
                        {
                            send_fail_count = 0;
                        }
                        else
                        {
                            send_fail_count++;
                        }
                        delay_ms(100);
                        upload_len = BuildUploadPacket(RevBuf, sizeof(RevBuf), BLE_BATCH_SIZE, ble_device_count - BLE_BATCH_SIZE);
                        sent_len = send(SOCK_TCPC, RevBuf, upload_len);
                        if(sent_len > 0)
                        {
                            send_fail_count = 0;
                        }
                        else
                        {
                            send_fail_count++;
                        }
                        if(send_fail_count >= MAX_SEND_FAIL)
                        {
                            Serial_SendString("[NET] Send failed, closing...\r\n");
                            close(SOCK_TCPC);
                            send_fail_count = 0;
                        }
                    }
                }
            }
            Serial_ClearBuffer();
        }
        if((uint32_t)(millis() - last_send_time) >= 10000)  //每10秒发送一次心跳
        {
            uint16_t sent_len = send(SOCK_TCPC, TEST_buff, sLen);
            if(sent_len > 0)
            {
                send_fail_count = 0;
            }
            else
            {
                send_fail_count++;
                if(send_fail_count >= MAX_SEND_FAIL)
                {
                    Serial_SendString("[NET] Heartbeat failed, closing...\r\n");
                    close(SOCK_TCPC);
                    send_fail_count = 0;
                }
            }
            last_send_time = millis();
        }
        if((uint32_t)(millis() - led_toggle_time) >= 500)  //每500ms切换LED状态
        {
            LED_Toggle();
            led_toggle_time = millis();
        }
        break;
    case SOCK_CLOSE_WAIT:        /*socket处于等待关闭状态*/
        close(SOCK_TCPC);
        break;
    case SOCK_FIN_WAIT:          /*socket处于FIN等待状态*/
    case SOCK_CLOSING:           /*socket处于关闭中状态*/
    case SOCK_LAST_ACK:          /*socket处于最后确认状态*/
        close(SOCK_TCPC);
        break;
    }

	}
 }

