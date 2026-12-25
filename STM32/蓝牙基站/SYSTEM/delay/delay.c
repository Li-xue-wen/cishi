#include "delay.h"

static __IO uint32_t millis_counter;

void delay_init(void)
{
	millis_counter = 0;
	if(SysTick_Config(SystemCoreClock / 1000))
  { 	
		
  }
}								    

static __IO uint32_t TimingDelay;
void delay_ms(__IO uint32_t  nTime)
{	 		  	  
  TimingDelay = nTime;

  while(TimingDelay != 0);
 	    
} 

void TimingDelay_Decrement(void)
{
  if (TimingDelay != 0x00)
  { 
    TimingDelay--;
  }
	millis_counter++;
}

uint32_t millis(void)
{
	return millis_counter;
}