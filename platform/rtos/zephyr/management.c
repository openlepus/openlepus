#include <strings.h>
#include <zephyr/kernel.h>
#include <zephyr/net/http/server.h>
#include <zephyr/net/http/service.h>
#include <zephyr/net/net_if.h>
#include <zephyr/net/socket.h>

extern struct k_mutex switch_lock;
extern void lan_sync(void);
extern bool lan_host(int fd, const char *host);
extern uint8_t *management_buffer(int write);
extern void snapshot(int64_t now);
extern int apply_port(int64_t now);
extern void expire(int64_t now);
static uint8_t *state, *edit;
static uint8_t symbol[] = {
#include "symbol.inc"
};
static uint8_t page[] = {
#include "page.inc"
};
static uint8_t wasm[] = {
#include "switch.inc"
};
static uint16_t port = 80;
#define ADDRESS "10.0.2.15"
HTTP_SERVICE_DEFINE(management, "0.0.0.0", &port,
                    CONFIG_HTTP_SERVER_MAX_CLIENTS, 6, NULL, NULL, NULL);
#define ASSET(name, path, mime)                                                \
  static struct http_resource_detail_static name##_detail = {                  \
      .common = {.type = HTTP_RESOURCE_TYPE_STATIC,                            \
                 .bitmask_of_supported_http_methods = BIT(HTTP_GET),           \
                 .content_type = mime},                                        \
      .static_data = name,                                                     \
      .static_data_len = sizeof(name)};                                        \
  HTTP_RESOURCE_DEFINE(name##_resource, management, path, &name##_detail)
ASSET(symbol, "/symbol.svg", "image/svg+xml");
ASSET(page, "/", "text/html");
ASSET(wasm, "/switch.wasm", "application/wasm");

HTTP_SERVER_REGISTER_HEADER_CAPTURE(lab_header, "X-OpenLepus");
HTTP_SERVER_REGISTER_HEADER_CAPTURE(host_header, "Host");
static const struct http_header no_store[] = {{"Cache-Control", "no-store"}};

// The dynamic resource holds one client until completion or abort.
// Reject requests without the lab host and custom browser header.
// This does not authenticate local clients.
static int api(struct http_client_ctx *client, enum http_data_status status,
               const struct http_request_ctx *request,
               struct http_response_ctx *response, void *user) {
  static size_t used;
  static bool host, lab;
  if (status == HTTP_SERVER_DATA_ABORTED) {
    used = 0;
    host = lab = false;
    return 0;
  }
  for (size_t i = 0; i < request->header_count; i++) {
    const struct http_header *h = &request->headers[i];
    if (!strncasecmp(h->name, "X-OpenLepus", 12))
      lab = !strcmp(h->value, "switch");
    if (!strncasecmp(h->name, "Host", 5))
      host = lan_host(client->fd, h->value);
  }
  if (used > 28 || request->data_len > 28 - used) {
    used = 29;
  } else if (request->data_len) {
    memcpy(edit + used, request->data, request->data_len);
    used += request->data_len;
  }
  if (status != HTTP_SERVER_DATA_FINAL)
    return 0;
  int result = 200;
  k_mutex_lock(&switch_lock, K_FOREVER);
  int64_t now = k_uptime_get();
  expire(now);
  lan_sync();
  if (!host || !lab)
    result = 403;
  else if (client->method == HTTP_POST)
    result = ((used == 28 && edit[4] >= 6 && edit[4] <= 9) ||
              (used == 24 && edit[4] <= 5))
                 ? apply_port(now)
                 : 400;
  if (result == 200 && client->method == HTTP_POST)
    lan_sync();
  if (result == 200)
    snapshot(now);
  k_mutex_unlock(&switch_lock);
  used = 0;
  host = lab = false;
  response->status = result;
  response->body = result == 200 ? state : (const uint8_t *)"Rejected";
  response->body_len = result == 200 ? 5860 : 8;
  response->headers = no_store;
  response->header_count = 1;
  response->final_chunk = true;
  return 0;
}

static struct http_resource_detail_dynamic data = {
    .common = {.type = HTTP_RESOURCE_TYPE_DYNAMIC,
               .bitmask_of_supported_http_methods =
                   BIT(HTTP_GET) | BIT(HTTP_POST),
               .content_type = "application/octet-stream"},
    .cb = api};
HTTP_RESOURCE_DEFINE(data_resource, management, "/switch", &data);

int management_start(void) {
  struct net_if *iface =
      net_if_lookup_by_dev(DEVICE_DT_GET(DT_NODELABEL(management)));
  struct in_addr ip, mask;
  if (!iface || net_addr_pton(AF_INET, ADDRESS, &ip) ||
      net_addr_pton(AF_INET, "255.255.255.0", &mask))
    return -1;
  net_if_set_default(iface);
  if (!net_if_ipv4_addr_add(iface, &ip, NET_ADDR_MANUAL, 0) ||
      !net_if_ipv4_set_netmask_by_addr(iface, &ip, &mask))
    return -1;
  state = management_buffer(0);
  edit = management_buffer(1);
  return http_server_start();
}
