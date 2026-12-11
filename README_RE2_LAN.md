# RE2 LAN Co-op — development prototype

Experimental two-PC LAN layer built on the uploaded RE2 Coop HUNK v1.6.1 script.

## Prototype features

- Native Win64 UDP transport loaded by REFramework.
- Direct host/client connection over the same local network.
- Replication of the remote player's mapped actions and analog movement into the local HUNK player-2 input path.
- Remote mouse/right-stick aiming.
- Room check and occasional position correction.
- Experimental door-open replay, world-item removal and full inventory snapshots into the remote HUNK.
- Experimental downward-only HP reconciliation for matching living enemies by persistent GUID.
- Read-only campaign/cutscene state exchange to detect whether both peers are at the same story event.

## Important limits

This is not a finished multiplayer release. The experimental door, item, inventory and living-enemy HP features have not been verified with two live game instances. Enemy death, AI, hit reactions, limbs, drops, player health, puzzle flags, cutscene barriers, save progression and revive are not synchronized. The story channel observes and compares state; it does not force story events. Both PCs must use matching game builds, matching HUNK files, the same campaign/save GUID and the same room key. Use on a trusted LAN only; do not expose UDP 27020 to the public internet.

The HUNK script reports MOD_VERSION 1.6.1. Its old header comment says 1.5.2-Revised, but the internal version and install-check script both report 1.6.1.

## Build and validation

The GitHub Actions workflow:
- checks the bridge Lua syntax with Lua 5.4;
- compiles the native transport for Windows x64;
- packages the install folder as the re2coop-lan-install artifact.

## Install

1. Open the Actions tab and download the latest successful re2coop-lan-install artifact.
2. Extract the ZIP into the RE2 game root folder. It includes the network DLL, Lua bridge, patched HUNK main script, install-check script, controller helper and font.
3. Start the game on both PCs and load the same save.
4. Confirm the RE2 Co-op install check reports no errors.

## Configure

Edit reframework/data/re2coop_net_config.ini on both PCs.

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

Replace HOST_LAN_IPV4 with the host PC's local IPv4 address. Both PCs must use the same room value. Allow RE2 through Windows Firewall on the host for private networks. No Steam or Radmin VPN is used for a same-LAN connection.

## World synchronization diagnostics

Reference research and implementation constraints: [docs/REFERENCE_IMPLEMENTATIONS.md](docs/REFERENCE_IMPLEMENTATIONS.md).

The bridge now contains experimental observe-and-replay hooks for door opening and world-item removal. Door events use the RE2 `GimmickDoorBase` methods. Item events use `SetItem.setVanish` and prefer the native `SetItemSaveData.ItemPositionGuid`; name plus nearest world position is only a fallback when the GUID is unavailable. Inventory snapshots from each local player are applied to the remote HUNK inventory as an experimental mirror. Scenario and active cutscene timeline state are exchanged for comparison only; no story events are forced. Living enemy HP is reconciled downward by persistent enemy GUID; death, AI, reactions, limbs and drops are not synchronized. Door, item, inventory, enemy HP and story observation remain unverified against two live game instances. Puzzle flags, cutscene barriers and save progression are not synchronized.

The optional `re2coop_world_probe.lua` runs once after a player is loaded. It does not change the game. It records the exact methods and fields exposed by the installed RE2 build plus registered/active enemy GUIDs and HP, persistent item GUIDs, door map/folder identity, campaign scenario and active cutscene timeline details. Output: `reframework/data/re2coop_world_probe.txt`. This is used to select build-correct observation hooks before enabling any world-state writes.

## First test

1. Open REFramework > Script Generated UI > RE2 LAN Co-op on both PCs.
2. Confirm transport is connected, bridge says Remote controls active, and Story observation says matched.
3. Confirm Inventory shows local=true and remote=true on both PCs.
4. Test walking, turning, aiming and firing one player at a time.
5. Pick up one common ammo item; verify it disappears on both screens and appears in the remote HUNK inventory.
6. Open one ordinary door and verify the same door opens on the other PC.
7. Enemy death/AI, puzzle flags, cutscene barriers and save progression are still not synchronized.
