#pragma once

#ifdef POWER_TRIAL
void power_init(void);
void power_stop(void);
int power_write(int state);
#endif
