// One live snapshot subscriber, one queued state. Send a heartbeat each second.
static void stream(void *arg) {
  int value = relay;
  for (;;) {
    xQueueReceive(changes, &value, 0);
    const char *data = payload(4, value);
    if (!send_all((int)arg, data, strlen(data)))
      break;
    xQueueReceive(changes, &value, pdMS_TO_TICKS(1000));
  }
  close((int)arg);
  xSemaphoreGive(stream_free);
  vTaskDelete(NULL);
}
