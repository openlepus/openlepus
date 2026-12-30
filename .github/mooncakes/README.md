# OpenLepus

OpenLepus is a MoonBit networking system for embedded devices.
Version 0.0.1 is a feasibility demonstration on the Banana Pi BPI-R3 and
an ESP32-C2 smart plug.

Install the source module with `moon add openlepus/openlepus@0.0.1` and import
`openlepus/openlepus/model/plug` for the shared plug policies.
The model runs on Native and JS. The dashboard targets JS and the Linux
services target Native. The EFI and RTOS application libraries require
their platform adapters and SDKs for final linking.

See the [tagged repository](https://github.com/openlepus/openlepus/tree/v0.0.1)
for device build instructions and [GitHub Releases](https://github.com/openlepus/openlepus/releases/tag/v0.0.1)
for installable images.
