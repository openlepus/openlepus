#pragma once
#include <stddef.h>

long boot_us(void);
int load(const char *path, char *buf, size_t size);
int proc(int pid, const char *key, char *buf, size_t size);
long field(const char *buf, const char *key);
long pss(int pid);
int pidfile(const char *path);

struct task_stat { long parent, ticks, start; };
// One for a live task, zero for a disappearing task, negative for malformed data.
int task_stat(int pid, struct task_stat *task);
