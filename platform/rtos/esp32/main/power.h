#pragma once

#ifdef POWER_TRIAL
#define POWER_WINDOW_US (5LL * 60 * 1000000)
const char *power_session(void);
void power_init(void);
void power_stop(void);
int power_write(int state);
#endif
