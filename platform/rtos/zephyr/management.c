#include <strings.h>
#include <zephyr/kernel.h>
#include <zephyr/net/http/server.h>
#include <zephyr/net/http/service.h>
#include <zephyr/net/net_if.h>
#include <zephyr/net/socket.h>

extern struct k_mutex switch_lock;
int management_start(void);
static uint8_t state[5860], edit[28];
static char hostname_buf[16];
static uint32_t address;
static int host_length, numeric, method, length, result;
static bool queued;
K_SEM_DEFINE(completed, 0, 1);

// One dynamic resource, one outstanding request. The main loop holds
// switch_lock from take through finish, so cancellation cannot cross turns.
int http_take(uint8_t *body, uint8_t *name, uint32_t *info) {
  if (!queued)
    return 0;
  memcpy(body, edit, sizeof(edit));
  memcpy(name, hostname_buf, sizeof(hostname_buf) - 1);
  info[0] = address;
  info[1] = host_length;
  info[2] = numeric;
  info[3] = method;
  info[4] = length;
  return 1;
}

void http_finish(int status, const uint8_t *snapshot) {
  if (status == 200)
    memcpy(state, snapshot, sizeof(state));
  result = status;
  queued = false;
  k_sem_give(&completed);
}

static bool capture_host(int fd, const char *value) {
  struct sockaddr_in local;
  socklen_t n = sizeof(local);
  if (zsock_getsockname(fd, (struct sockaddr *)&local, &n))
    return false;
  address = ntohl(local.sin_addr.s_addr);
  if (address == 0x0a00020f)
    return !strncmp(value, "127.0.0.1:", 10);
  char ip[16];
  size_t size = strlen(value);
  if (size >= sizeof(hostname_buf) ||
      !net_addr_ntop(AF_INET, &local.sin_addr, ip, sizeof(ip)))
    return false;
  host_length = size;
  memcpy(hostname_buf, value, size);
  numeric = !strcmp(ip, value);
  return true;
}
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
      host = capture_host(client->fd, h->value);
  }
  if (used > 28 || request->data_len > 28 - used) {
    used = 29;
  } else if (request->data_len) {
    memcpy(edit + used, request->data, request->data_len);
    used += request->data_len;
  }
  if (status != HTTP_SERVER_DATA_FINAL)
    return 0;
  k_mutex_lock(&switch_lock, K_FOREVER);
  k_sem_reset(&completed);
  method = client->method == HTTP_POST;
  length = used;
  if (!host || !lab)
    address = 0;
  queued = true;
  k_mutex_unlock(&switch_lock);
  if (k_sem_take(&completed, K_SECONDS(2))) {
    k_mutex_lock(&switch_lock, K_FOREVER);
    if (queued) {
      queued = false;
      result = 503;
    }
    k_mutex_unlock(&switch_lock);
  }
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
  return http_server_start();
}
