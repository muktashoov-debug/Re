# RE2 World Synchronization Research

Status: research notes for the LAN co-op prototype. Nothing in this document claims that world synchronization is implemented.

## Confirmed RE2-specific entry points

The REFramework RE2 TDB70 internal SDK definitions identify:

- `app.ropeway.EnemyManager` (native type: `RopewayEnemyManager`)
- Its managed collections: `enemyInfos`, `enemyControllers`, and `gameObjects`
- Enemy lifecycle queues: `instantiateRequests` and `destroyRequests`
- Save-related enemy data: `guidsToSaveData`
- `app.ropeway.enemy.EmCommonContext` includes `enemyGameObject`, `isEliminated`, `instanceStatus`, and active/standby-area flags.

These names are useful discovery targets, but collection contents, stable IDs, and safe callable methods still need runtime validation against the exact game build. Do not read native structure offsets directly from a Lua script.

The REFramework helper `scripts/utility/RE2.lua` also confirms the supported managed access pattern for:
- `app.ropeway.PlayerManager:get_CurrentPlayer()`
- `app.ropeway.survivor.Inventory` on the current player
- `app.ropeway.survivor.Equipment` and the equipped weapon.

The existing HUNK co-op script already contains working inventory helpers for player 2 and an optional shared-inventory mode. That is a useful starting point for item/inventory event capture, but it is local to one game process.

## Synchronization model

Use the host as the authority for persistent world state. Clients send intents; the host validates them and broadcasts committed events. Never let both clients independently decide whether a unique key item, puzzle, or one-time story trigger has been consumed.

### Event envelope

Every event should carry:
- protocol version
- room/session ID
- monotonically increasing host event ID
- event type
- scenario/campaign identifier
- map/room identifier
- stable object identifier (game GUID/context ID where available)
- compact payload

### Persistent event types

1. `story_flag`: scenario flags, puzzle completion, medallions, switches, scripted objectives.
2. `door_state`: locked/unlocked/open state and required key/condition.
3. `item_claimed`: stable pickup ID, item type, quantity, claiming player.
4. `inventory_delta`: add/remove/equip/use item; host validates capacity and unique-item rules.
5. `enemy_state`: stable enemy ID, HP, alive/dead, relevant AI/animation state.
6. `room_transition`: destination map/room and transition token.
7. `cutscene_state`: start/finish/skip agreement and story barrier.
8. `save_checkpoint`: authoritative checkpoint and scenario progress revision.

### Enemy authority

Do not continuously overwrite every enemy transform from the network. Start with host-authoritative enemy identity, HP, death/elimination and major state changes. Let each local game simulate its own enemy AI where possible, then reconcile important outcomes. If the same enemy is not instantiated on both clients, investigate RE2's enemy manager/context spawn lifecycle before attempting remote spawning.

### Story progression

A shared campaign requires more than synchronizing door visuals. The host must own the scenario flags and unique objective claims. A room transition or cutscene should pause/hold both clients at a barrier until both have reached a compatible state. Saves must be written from one authoritative progression snapshot or handled by a dedicated shared checkpoint format.

## Required next reverse-engineering work

1. Use REFramework Object Explorer on the exact supported game build to inspect `app.ropeway.EnemyManager`, its collection element types, enemy controller/context types, and their methods.
2. Identify stable GUID/context IDs for enemy and pickup instances; do not use list indices as network IDs.
3. Inspect the game methods called when a pickup is claimed, an item is added/removed, a door is unlocked, and a puzzle/story flag is committed.
4. Hook those methods for observation first. Log arguments/results and compare two identical local runs before adding network mutation.
5. Build one vertical slice: host claims one unique key item -> client receives the event -> matching pickup disappears -> both inventories/progression agree -> the corresponding door unlocks.
6. Only then expand to enemy death synchronization, room transitions, cutscenes, and full campaign progression.

## Current prototype boundary

The existing UDP DLL and Lua bridge are transport/input replication only. They do not yet implement any of the event types above. Do not describe the project as a working multiplayer campaign until the vertical slice has been tested on two separate PCs.
