# Compose stacks

[Inventory](../inventory.json) assigns stacks to nodes. All three managed stacks run on devbox. The mini’s independent OrbStack workloads are outside this list.

| Guide | Unit | Persistent state |
| --- | --- | --- |
| [Media](media-server/README.md) | `stack@media-server` and `fleet-playback` | Media root, app configuration and library |
| [Langfuse](langfuse/README.md) | `stack@langfuse` | Named volumes for databases, queue and objects |
| [Monitoring](monitoring/README.md) | `stack@monitoring` | Gatus history volume and optional local webhook |

## Bootstrap

Run [setup-stacks.sh](setup-stacks.sh) on devbox after the initial sync. It creates media directories and missing media credentials, initializes Langfuse settings when assigned, installs the [systemd template](systemd/stack@.service) and enables assigned units for boot, except on-demand stacks (inventory `on_demand`), which the portal starts and stops and which keep their last state across reboots. Enabling a unit does not immediately start it. Configure the optional monitoring webhook separately. The generated Gatus configuration must exist before starting monitoring.

Preserve existing environments and private state. Never regenerate credentials to repair a running database. The template assumes the devbox account and directory layout. Review both before onboarding another Linux host.

## Operations

- From the Air run `bin/fleet stacks devbox status` or `bin/fleet stacks devbox health`. The latter queries the node agent. Use [route checks](../docs/operations.md#check-the-running-fleet) for a client perspective.
- The [stack CLI](stacks.sh) wraps Docker Compose. `up` reconciles a changed definition. `restart` restarts existing containers. `down` interrupts the stack. Name the target explicitly because the default can affect every assigned stack.
- Use systemd or portal controls for media lifecycle changes. Compose actions alone can leave systemd state and the helper out of sync.
- Treat CPU and memory limits as ceilings. Budget for the shared HDD, filesystem cache and concurrent activity. See the [23 December measurements](../docs/reports/2026-12-23.md) and [30 December resource headroom report](../docs/reports/2026-12-30.md) before changing limits.
