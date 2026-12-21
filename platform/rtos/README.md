# Zephyr RTOS switch target

The Zephyr target builds a five-port software switch with VLAN and port
management, a Web dashboard, configuration trials and rollback, and per-VLAN
IPv4, DHCPv4 and local DNS services. Portable MoonBit owns forwarding and
service decisions; the Zephyr adapter supplies packet I/O, time and emulated
flash. The independent [lab and client tests](../../tests/zephyr/README.md)
document the build, configuration, recovery and verification commands.

This target has **only been run in QEMU**, using Zephyr 4.3.0 on
`qemu_cortex_a53`. Physical boards, switch hardware, throughput, power-loss
behavior and flash endurance have not been validated. The image is for an
isolated lab: management uses plaintext HTTP without authentication, and
QEMU supplies a test random source. Do not expose it to untrusted networks.
