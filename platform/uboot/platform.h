// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <stdint.h>

int rescue_net_open(unsigned char mac[6]);
int rescue_net_rx(unsigned char *data, unsigned int capacity);
int rescue_net_tx(const unsigned char *data, unsigned int size);
uint32_t rescue_now(void);
int rescue_poll(void);
void rescue_log(const char *text);
