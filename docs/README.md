# Fleet documentation

[Home and service directory](../README.md) · [Agent instructions](../AGENTS.md)

| Task | Start here |
| --- | --- |
| Deploy a change, check revisions or recover | [Operations](operations.md) |
| Interpret CPU, RAM, pressure, workload or UPS readings | [Telemetry](telemetry.md) |
| Diagnose LAN, tailnet or proxy routes | [Network](network.md) |
| Restore a host or add a machine | [Onboarding](onboarding.md) · [devbox](../hosts/devbox/README.md) · [mini](../hosts/mini/README.md) · [Air](../hosts/air/README.md) |
| Operate services | [Stack index](../stacks/README.md) · [Rex](rex.md) · [Kapitsa](kapitsa.md) |
| Understand tracked configuration and recovery boundaries | [Git and private state](config-in-git.md) |

## Reports

[23 December 2026 — fleet audit and deployment](reports/2026-12-23.md), [30 December 2026 — devbox resource headroom](reports/2026-12-30.md) and [31 December 2026 — macOS background process audit and headless T3 cleanup](reports/2026-12-31.md) record measurements, changes and remaining risks. Reports describe a point in time. For current values check the inventory, the relevant Compose file and the deployed revision.

Keep reusable procedures here, machine-specific instructions under `hosts/<node>/`, and application procedures with the relevant stack. Add new dated reports under `docs/reports/` and link them here.
