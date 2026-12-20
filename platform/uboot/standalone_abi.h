// SPDX-License-Identifier: BSD-2-Clause
/* Copyright (c) 2026 the OpenLepus contributors.
 *
 * Redistribution and use in source and binary forms, with or
 * without modification, are permitted provided that the following
 * conditions are met:
 *
 * 1. Redistributions of source code must retain the above
 *    copyright notice, this list of conditions and the following
 *    disclaimer.
 * 2. Redistributions in binary form must reproduce the above
 *    copyright notice, this list of conditions and the following
 *    disclaimer in the documentation and/or other materials
 *    provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND
 * CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,
 * INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
 * SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR
 * OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE,
 * EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */
#ifndef OPENLEPUS_STANDALONE_ABI_H
#define OPENLEPUS_STANDALONE_ABI_H

#include <stdint.h>

#define STANDALONE_API_MAGIC 0x4f4c5253u
#define STANDALONE_API_VERSION 1
#define STANDALONE_FRAME_MAX 1514

/* The standalone app owns its buffers. No callbacks survive its return. */
struct standalone_api {
	uint32_t magic;
	uint16_t version;
	uint16_t size;
	int (*net_open)(unsigned char mac[6]);
	int (*net_rx)(unsigned char *dst, unsigned int capacity);
	int (*net_tx)(const unsigned char *src, unsigned int length);
	void (*net_close)(void);
	uint32_t (*now_ms)(void);
	int (*poll_console)(void);
	void (*log)(const char *text);
};

#endif
