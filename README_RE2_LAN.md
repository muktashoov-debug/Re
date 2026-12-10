# RE2 LAN Co-op — development branch

This branch is an experimental network layer for the existing RE2 Coop HUNK mod.

## What this prototype does

- Adds a native Win64 UDP transport DLL for REFramework.
- Uses a shared room key and a direct LAN host/client connection.
- Exchanges small JSON snapshots through REFramework's data folder.
- Replays the remote player's mapped input into the local HUNK player-2 controller path.
- Sends movement axes, action buttons, room identifier and player transform.

## Current limitations

This is not yet a complete multiplayer release. Enemy health/AI, item ownership, inventory, puzzle state, door state, cutscenes, save progression, death/revive and network recovery are not authoritative or fully synchronized. Both PCs should use matching game builds, matching HUNK mod files, the same campaign/save state and the same room name. This transport is intended for a trusted local network only; do not expose it to the public internet.

The uploaded main script reports st.MOD_VERSION = "1.6.1". Its header comment still says "1.5.2-Revised"; the install-check script also expects 1.6.1.

## Build

GitHub Actions builds re2coop_net.dll for Windows x64. Download the re2coop-net-win64 artifact from the workflow run.

## Install

1. Install matching REFramework and the HUNK co-op mod on both PCs.
2. Put re2coop_net.dll in reframework/plugins/.
3. The install package places re2coop_net.lua in reframework/autorun/.
4. The install package includes the matching HUNK main/check scripts and the small API export needed by the bridge.
5. Start the game once; the bridge creates re2coop_net_config.ini in reframework/data/.

## Configure

Host PC:
enabled=1
role=host
host_ip=
port=27020
room=RE2LAN

Client PC:
enabled=1
role=client
host_ip=HOST_LAN_IPV4
port=27020
room=RE2LAN

Both PCs must use exactly the same room value. Allow the mod through Windows Firewall on the host for private networks. The client connects to the host's local IPv4 address. No Steam or Radmin VPN is used for a same-LAN connection.

## Test order

1. Confirm both transport status panels report a link.
2. Confirm both characters are in the same room.
3. Test movement, camera, aiming and firing with one player at a time.
4. Test enemy damage and inventory only after input replication is stable.
