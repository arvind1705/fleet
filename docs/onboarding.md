# Adding a machine

Start with the [network plan](network.md) and [deployment workflow](operations.md). Keep private values on the machine.

## Prepare access

1. Reserve the LAN address. On macOS use a fixed private Wi-Fi address. Enroll Tailscale, check the machine name and key-expiry policy, and verify the tailnet address.
2. Install the Air's public SSH key. Add the workstation alias using [hosts/ssh_config.example](../hosts/ssh_config.example). Test key access before hardening SSH. Verify both LAN and remote access with a recovery path available.
3. Adapt the relevant baseline under `hosts/<node>/`. Review user, directories, network devices, power, boot jobs and permissions. [Devbox](../hosts/devbox/README.md) and [mini](../hosts/mini/README.md) are machine-specific examples. Install Python 3.9+ and Docker with the Compose plugin where required.

## Register and deploy

1. Add the node in [inventory.json](../inventory.json). Include title, role, OS, LAN and tailnet addresses, Tailscale name, SSH alias, absolute fleet directory, agent port, logical CPU thread count, stacks and controls. Keep exactly one edge. Set monitoring overrides and UPS capability as needed.
2. Add [services](operations.md#add-a-service) and a host README. Specify whether each endpoint uses a direct URL, an edge hostname or a loopback upstream.
3. Both [inventory lookup](../scripts/inv.py) and [agent startup](../agent/fleet-agent.py) infer the node only when its OS is unique. Before adding another node with the same OS, configure `FLEET_NODE` for **each affected machine** in installed units or plists and standalone stack commands. The CLI passes it to role installers, which does not persist it in the running agent. Test role and stack selection before rollout.
4. Regenerate the service directory, validate, commit and publish. For a clone, check out the public repository at the configured directory. For a runtime copy use `bin/fleet sync <node>`. Review the devbox-specific paths in stack bootstrap before assigning stacks.
5. Configure private settings locally, install the baseline, apply the node and then apply the edge. Start configured stacks using their [runbooks](../stacks/README.md). Verify revisions, agent reachability, monitoring, application routes and supervised reboot recovery.
6. For [Rex](rex.md), configure local sockets and SSH access. For an edge move, also review DNS, Serve, monitoring and watchdog dependencies before retiring any old routes.
