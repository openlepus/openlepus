#define NO_SYS 1
#define LWIP_SOCKET 0
#define LWIP_NETCONN 0
#define LWIP_IPV6 0
#if defined(OPENLEPUS_RESCUE_PROBE) || defined(OPENLEPUS_RESCUE_DNS) || defined(OPENLEPUS_RESCUE_MDNS)
#define LWIP_UDP 1
#define MEMP_NUM_UDP_PCB 1
#else
#define LWIP_UDP 0
#endif
#define LWIP_DNS 0
#ifdef OPENLEPUS_RESCUE_MDNS
#define LWIP_IGMP 1
#define LWIP_MULTICAST_TX_OPTIONS 1
#endif
#ifdef OPENLEPUS_RESCUE_DNS
// Limit pending handshakes independently of accepted DNS connections.
#define TCP_LISTEN_BACKLOG 1
#endif
#define LWIP_ICMP 0
#ifdef OPENLEPUS_RESCUE_METRICS
#define LWIP_STATS 1
#else
#define LWIP_STATS 0
#endif
#define LWIP_NETIF_HOSTNAME 0
#define LWIP_SINGLE_NETIF 1
#define LWIP_NETIF_TX_SINGLE_PBUF 1
#define IP_REASSEMBLY 0
#define IP_FRAG 0
#define MEM_ALIGNMENT 8
#define MEM_SIZE 65536
#define TCP_MSS 1460
#define TCP_WND 8192
// Each embedded browser asset, including headers, fits one bounded response.
#ifdef OPENLEPUS_RESCUE_TLS
#define TCP_SND_BUF 17408
#else
#define TCP_SND_BUF 16384
#endif
#define MEMP_NUM_TCP_PCB 24
#define TCP_QUEUE_OOSEQ 0
#define SYS_LIGHTWEIGHT_PROT 0
#define MEMP_NUM_TCP_SEG 48
