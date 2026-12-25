#include "MyTCP_Clinet.h"
/*-------------------------------------------------*/
/*                  消息队列                       */
/*-------------------------------------------------*/
uint8_t  remote_ip[4]={192,168,3,31};										/*远端IP地址*/ //服务器IP地址    如果是作为服务端，这个IP地址就不用管
uint16_t remote_port=8181;																/*远端端口号*/  //服务器的端口号    如果作为服务端 这个端口就不用管

uint16_t local_port=8181;	                    						/*定义本地端口*/   // 作为服务端，这个IP地址一定要定义好。

uint8_t RevBuf[2048];	  //接收缓存	

//uint8_t TEST_buff[] ="辽宁省沈阳市皇姑区 12 12 121 21 21";  //本都测试函数
uint8_t TEST_buff[] ={"沈阳市 皇姑区huangguq铁西区"};  //本都测试函数

uint16_t sLen = sizeof(TEST_buff); //发送数据长度。

//uint8_t c;   //通过串口做的输入函数的值
uint8_t buff[2048];
uint8_t send_test[] = {"辽宁省沈阳市融创中心冲上中路13213131321321321321321666666666"};
uint8_t	send_len = sizeof(send_test);
uint16_t len=0;


/*-------------------------------------------------*/
/*函数名：通讯函数                                 */
/*-------------------------------------------------*/
void MyTCP_Clinet_Handler(void)
{	
	
	

	
	while(1)
	{
		
		//do_tcp_client();
		////**本例程实验UDP测试。***/////
			do_udp();

		osDelay(50);
	}

}


void do_tcp_client(void)
{
	printf("网络已完成初始化!\r\n");
	printf("实验程序--WIZnet W5500\r\n");
	//printf(" 现在IP地址 192.168.3.50\r\n");
	//printf("%s\r\n",remote_ip);
	//scanf("%c\n",&c);
	printf("在Dos命令行中输入cmd之后,输入ping %d.%d.%d.%d \r\n",remote_ip[0],remote_ip[1],remote_ip[2],remote_ip[3]); 
	
	
	W5500_ChipInit();
	osDelay(50);
	uint16_t Len,Net_Status; //局部变量。
		
	    Net_Status = getSn_SR(SOCK_TCPC);
 
 
    switch(Net_Status)                  /*获取socket的状态*/
    {
    case SOCK_CLOSED:                   /*socket处于关闭状态*/
        socket(SOCK_TCPC,Sn_MR_TCP,local_port,Sn_MR_ND);
        break;
    case SOCK_INIT:                      /*socket处于初始化状态*/
       
				//connect(SOCK_TCPC,Parameters.ServerIP,Parameters.ServerPort);/*socket连接服务器*/
			//	connect(SOCK_TCPC,remote_ip,remote_port);/*socket连接服务器*/
				listen(SOCK_TCPC);   //做为服务端。
		     break;
    case SOCK_ESTABLISHED:               /*socket处于连接建立状态*/
        if(getSn_IR(SOCK_TCPC) & Sn_IR_CON) 
        {
            setSn_IR(SOCK_TCPC, Sn_IR_CON);      /*清除接收中断标志位*/
        }
        Len=getSn_RX_RSR(SOCK_TCPC);            /*获取接收的数据长度*/
        if(Len>0)  //接收到数据
        {
            recv(SOCK_TCPC,RevBuf,Len);     /*接收来自Server的数据*/    //接收到的数据。
						printf("显示收到的数据：%d.%d.%d.%d \r\n",TEST_buff[0],TEST_buff[1],TEST_buff[2],TEST_buff[3]); 
					  send(SOCK_TCPC,TEST_buff,sLen);    //返回给服务器   //发回的数据。
						
				}
        break;
    case SOCK_CLOSE_WAIT:        /*socket处于等待关闭状态*/
        close(SOCK_TCPC);
        break;
    }
}

void do_udp(void)
{  
		W5500_ChipInit();
		osDelay(50);
		uint16_t Len,Net_Status; //局部变量。
		
	  Net_Status = getSn_SR(SOCK_TCPC);

	
	switch(getSn_SR(SOCK_UDPS))                                                /*获取socket的状态*/
	{
		case SOCK_CLOSED:                                                        /*socket处于关闭状态*/
			socket(SOCK_UDPS,Sn_MR_UDP,local_port,0);   //unused socket  为使用    /*初始化socket*/
		break;		
		case SOCK_UDP:                                                           /*socket初始化完成*/
			if(getSn_IR(SOCK_UDPS) & Sn_IR_RECV)
			{
				setSn_IR(SOCK_UDPS, Sn_IR_RECV);                                     /*清接收中断*/
			}
			if((len=getSn_RX_RSR(SOCK_UDPS))>0)                                    /*接收到数据*/
			{
				buff[len-8]=0x00; 																									 /*添加字符串结束符*/
				recvfrom(SOCK_UDPS,buff, len, remote_ip,&remote_port);               /*W5500接收计算机发送来的数据*/                                                   
				printf("打印收到的数据\r\n%s\r\n",buff);                                               /*打印接收缓存*/ 
				sendto(SOCK_UDPS,send_test,send_len-8, remote_ip, remote_port);                /*W5500把接收到的数据发送给Remote*/
			}
			break;	
	}
}




/*-------------------------------------------------*/
/*函数名：发送指令函数                             */
/*-------------------------------------------------*/
