#pragma once

#ifdef POWER_TRIAL
const char *power_session(void);
void power_init(void);
void power_stop(void);
int power_write(int state);
#endif
