/*****************************************************************************
  文件: main.c
  作者: Zhengyu https://gzwelink.taobao.com
  版本: V1.0.0
  时间: 20200401
	平台:MINI-STM32F103C8T6

*******************************************************************************/
#include "delay.h"
#include "sys.h"
#include "wizchip_conf.h"
#include "socket.h"
#include "w5500.h"
#include "stdio.h"

#define SOCK_TCPC             1   /*Socket端口选择*/

//	W5500_SCS 	--->	 STM32_GPIOB12							/*W5500片选引脚*/
//	W5500_SCLK	--->	 STM32_GPIOB13							/*W5500时钟引脚*/
//  W5500_MISO	--->	 STM32_GPIOB14							/*W5500的MISO引脚*/
//	W5500_MOSI	--->	 STM32_GPIOB15							/*W5500的MOSI引脚*/
//	W5500_RST   --->   STM32_GPIOA8								/*W5500的RESET引脚*/

uint8_t  remote_ip[4]={192,168,31,205};									/*远程IP地址*/
uint8_t  Gateway_ip[4]={192,168,31,1};										/*网关地址*/
uint8_t  Board_ip[4]={192,168,31,5};										/*本机IP地址*/ 

uint16_t local_port=8888;	                    							/*本地端口*/
uint16_t remote_port=8888;													/*远程端口*/

uint8_t RevBuf[2048];	  //接收缓冲区	

uint8_t TEST_buff[] ="123456\n\r";  //测试数据
uint16_t sLen = sizeof(TEST_buff); //数据长度

uint16_t Len,Net_Status; //网络状态变量
uint32_t last_send_time = 0; //最后发送时间
uint32_t reconnect_delay = 0; //重连延时计数
uint8_t phy_link_status = 1; //PHY链路状态 1=连接 0=断开

void GPIO_Config_Init(void)
{
	GPIO_InitTypeDef  GPIO_InitStructure;

	RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA, ENABLE);	
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOB, ENABLE);	
	

	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_8;				
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP;
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;	
	GPIO_Init(GPIOA, &GPIO_InitStructure);					

	GPIO_InitStructure.GPIO_Pin = GPIO_Pin_12;				
	GPIO_InitStructure.GPIO_Mode = GPIO_Mode_Out_PP;
	GPIO_InitStructure.GPIO_Speed = GPIO_Speed_50MHz;	
	GPIO_Init(GPIOB, &GPIO_InitStructure);					


	
	RCC_APB2PeriphClockCmd(RCC_APB2Periph_AFIO, ENABLE);	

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
  RCC_APB1PeriphClockCmd(RCC_APB1Periph_SPI2 , ENABLE);
 RCC_APB2PeriphClockCmd(RCC_APB2Periph_GPIOA|RCC_APB2Periph_GPIOB, ENABLE);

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

void CheckPHYLink(void)
{
    uint8_t tmp;
    ctlwizchip(CW_GET_PHYLINK, (void*)&tmp);
    if(tmp != phy_link_status)
    {
        phy_link_status = tmp;
        if(tmp == PHY_LINK_OFF)
        {
            close(SOCK_TCPC);
            reconnect_delay = millis();
        }
    }
}

int main(void)
 {	
	delay_init();	    	
	GPIO_Config_Init();	
	RCC_Configuration();
	SPI_Config_init();
	W5500_ChipInit(); 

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
		
		Net_Status = getSn_SR(SOCK_TCPC);
		
    switch(Net_Status)                  
    {
    case SOCK_CLOSED:                   
				socket(SOCK_TCPC,Sn_MR_TCP,local_port,Sn_MR_ND);
        break;
    case SOCK_INIT:                      
				connect(SOCK_TCPC,remote_ip,remote_port);
        break;
    case SOCK_ESTABLISHED:               
        if(getSn_IR(SOCK_TCPC) & Sn_IR_CON) 
        {
            setSn_IR(SOCK_TCPC, Sn_IR_CON);      
        }
        Len=getSn_RX_RSR(SOCK_TCPC);            
        if(Len>0)  
        {
            recv(SOCK_TCPC,RevBuf,Len);    					
            send(SOCK_TCPC,RevBuf,Len);    	
        }
		
		if((uint32_t)(millis() - last_send_time) >= 1000)
		{
			send(SOCK_TCPC, TEST_buff, sLen);
			last_send_time = millis();
		}
        break;
    case SOCK_CLOSE_WAIT:        
        close(SOCK_TCPC);
        break;
    case SOCK_TIME_WAIT:         
        close(SOCK_TCPC);
        break;
    case SOCK_FIN_WAIT:          
        close(SOCK_TCPC);
        break;
    }
	}
 }