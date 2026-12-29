// The MoonBit owner fills one shared slot without waiting for the network.
// Each JSON object fits the 1536-byte HTTP slot. Leave room for SSE framing.
int begin_sample(void) {
  if (!readers || !xSemaphoreTake(available, 0))
    return 0;
  sampling = true;
  sample_end = sprintf(sample, "data: {\"hardware\":");
  return 1;
}
void begin_pool(void) {
  pool_end = sample_end + sprintf(sample + sample_end, ",\"pool\":");
}
void end_sample(int pool) {
  if (!pool)
    pool_end += sprintf(sample + pool_end, "null");
  pool_end += sprintf(sample + pool_end, "}\n\n");
  sampling = false;
  xSemaphoreGive(prepared);
  xTaskNotifyGive(sender);
}

// A single task owns every accepted stream. Drop a slow reader on a short
// write instead of queuing history or delaying another reader's relay event.
static bool push(int fd, const char *data, int n) {
  return send(fd, data, n, MSG_DONTWAIT) == n;
}
static void stream(void *arg) {
  struct subscriber clients[STREAM_LIMIT];
  int count = 0, last = -2;
  int64_t heartbeat = 0;
  for (;;) {
    ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(1000));
    int old = count;
    while (count < STREAM_LIMIT && xQueueReceive(incoming, &clients[count], 0)) {
      int mode = clients[count++].mode;
      if (mode) readers++;
    }
    bool fresh = xSemaphoreTake(prepared, 0);
    int value = relay;
    int64_t now = clock_ms();
    bool notify = value != last || now >= heartbeat || fresh;
    if (notify) {
      last = value;
      heartbeat = now + 1000;
    }
    const char *state = payload(4, value);
    for (int i = count - 1; i >= 0; --i) {
      struct subscriber c = clients[i];
      bool ok = (!notify && i < old) || push(c.fd, state, strlen(state));
      if (ok && fresh && c.mode)
        ok = push(c.fd, sample, pool_end);
      if (!ok) {
        if (c.mode) readers--;
        clients[i] = clients[--count];
        close(c.fd);
        xSemaphoreGive(slots);
      }
    }
    if (fresh)
      xSemaphoreGive(available);
  }
}
