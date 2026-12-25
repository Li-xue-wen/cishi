#ifndef __MyTCP_Clinet_H
#define __MyTCP_Clinet_H

/*-------------------------------------------------*/
/*                   头文件                        */
/*-------------------------------------------------*/
#include "main.h"

/*-------------------------------------------------*/
/*                    宏定义                       */
/*-------------------------------------------------*/

/*Socket 端口选择，可按自己的习惯定义*/
#define SOCK_TCPS             0
#define SOCK_HUMTEM			      0
#define SOCK_PING			        0
#define SOCK_TCPC             1
#define SOCK_UDPS             2
#define SOCK_WEIBO      	    2
#define SOCK_DHCP             3
#define SOCK_HTTPS            4
#define SOCK_DNS              5
#define SOCK_SMTP             6
#define SOCK_NTP              7


/*-------------------------------------------------*/
/*                  全局变量                       */
/*-------------------------------------------------*/




/*-------------------------------------------------*/
/*                   函数声明                      */
/*-------------------------------------------------*/
void MyTCP_Clinet_Handler(void);
void do_tcp_client(void);
void do_udp(void);
#endif
