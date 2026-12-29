#pragma once
struct netif;
struct pbuf;
int trial_ingress(struct pbuf *p, struct netif *in);
int trial_forward(struct pbuf *p);
#define LWIP_HOOK_IP4_INPUT(p, in) trial_ingress(p, in)
#define LWIP_HOOK_IP4_CANFORWARD(p, dest) trial_forward(p)
