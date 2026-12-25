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
uint8_t  remote_ip[4]={192,168,31,205};									/*Զ��IP��ַ*///������IP��ַ���������ڵ�IP��ַ
uint8_t  Gateway_ip[4]={192,168,31,1};										/*���ص�ַ*/
uint8_t  Board_ip[4]={192,168,31,5};										/*����IP��ַ*/ 

//////////////////////////////��������IP��ַ��������ȷ///////////////////////////////////////


uint16_t local_port=8888;	                    							/*���屾�ض˿�*///���Թ̶���8888��ʵ��ʱ����Ҫ��
uint16_t remote_port=8888;													/*Զ�˶˿ں�*/ //�������Ķ˿ںţ����Թ̶���8888��ʵ��ʱ����Ҫ��




uint8_t RevBuf[2048];	  //���ջ���	

uint8_t TEST_buff[] ="123456\n\r";  //���Ժ�������
uint16_t sLen = sizeof(TEST_buff); //�������ݳ��ȡ���ȡ���ȡ�


uint16_t Len,Net_Status; //�ֲ�������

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

	while(1)
	{
		Net_Status = getSn_SR(SOCK_TCPC);
		
    switch(Net_Status)                  /*��ȡsocket��״̬*/
    {
    case SOCK_CLOSED:                   /*socket���ڹر�״̬*/
				socket(SOCK_TCPC,Sn_MR_TCP,local_port,Sn_MR_ND);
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
        }else
				{
					send(SOCK_TCPC,TEST_buff,sLen);    //����Ĭ�ϵ�����
            delay_ms(1000);//�ȴ�1000ms
				}
        break;
    case SOCK_CLOSE_WAIT:        /*socket���ڵȴ��ر�״̬*/
        close(SOCK_TCPC);
        break;
    }

	}
 }

