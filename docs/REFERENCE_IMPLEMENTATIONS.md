# RE2 Co-op Reference Implementations

Research date: 2026-12-11

This project targets two independent RE2 processes over a direct LAN connection, without Steam, Radmin VPN, or an external lobby service. The references below are used to identify game-side hooks and failure modes, not to assume that their binaries or complete architectures are drop-in compatible.

## Reference A: Zwtzyyy / Resident-Evil-2-Multiplayer

Repository: https://github.com/Zwtzyyy/Resident-Evil-2-Multiplayer

The public README describes a from-scratch UDP co-op mod for RE2R Non-RT / DirectX 11. It uses a native networking plugin and a REFramework Lua bridge. Its Lua source contains concrete implementations for:

- Remote player input through the existing HUNK virtual-pad path.
- Door-open capture using observe-only hooks on `GimmickDoorBase.requestOpenByLever` and `setPeeked`, with a polling fallback using `_PeekedWork`.
- Door replay by stable scene GameObject name, using `requestOpenByLever` and the remote player's position to calculate the side.
- World-item pickup capture through an observe-only hook on `SetItem.setVanish`, restricted to items disappearing near a player.
- Matching the remote pickup by GameObject name plus world position, then calling `setVanish` locally.
- The TDB70 story-first observer improves identity further: `SetItem.get_SaveData()` → `SetItemSaveData.ItemPositionGuid`, with map/location and saved payload as separate evidence. The local LAN bridge now sends this stable GUID when available and falls back to name/position only when no GUID can be read.
- Optional player health mirroring through `HitPointController`.

The source explicitly labels door and world-item synchronization as separate world-sync phases. These are useful RE2-specific implementation references. The README targets Non-RT/TDB66; compatibility with this project's RT/TDB70 target must be checked rather than assumed. The public README does not claim complete shared story flags, puzzle state, cutscene barriers, or authoritative campaign saves.

## Reference B: Maaviis / re2-remake-coop

Repository: https://github.com/Maaviis/re2-remake-coop

The project's README describes a story-first campaign co-op prototype with host/guest character roles, campaign launch, cutscene coordination, checkpoint comparison, enemy observations, inventory observations, door observations, and world-item observations. Its own status report dated 2026-11-26 gives a project score of 57/100 and says that the end-to-end test with two real RE2 instances remains open. The documented transport and lobby rely on Steam, so that connection layer is not suitable for this project's no-Steam requirement.

The most reusable architectural principles are:

- Host-owned campaign progression and explicit readiness barriers.
- Compare actual native checkpoint/save data instead of trusting equal slot labels.
- Treat cutscene start/end/skip as a two-peer protocol, not a local animation toggle.
- Separate read-only engine observation from state mutation.
- Require fresh peer evidence and controlled failure behavior before continuing a campaign transition.
- Distinguish automated/simulated evidence from tests with two real game processes.


## Enemy-state reference (TDB 70)

The Maaviis engine adapter `enemy_state.lua` provides a much stronger identity model than scene names or object addresses. It reads:

- `EnemyManager.get_EnemyList()` for registered `EnemyManager.RegisterEnemyInfo` records, and `get_ActiveEnemyList()` for live controller membership.
- `RegisterEnemyInfo.get_GUID()`, `get_KindID()`, `get_Context()`, `get_ContextData()` and `get_Controller()`.
- `EnemyController.<ContextGUID>k__BackingField`, `<HitPoint>k__BackingField`, `get_IsLive()`, `get_IsActiveEnemy()`, `get_Setupped()`, `get_Loading()` and `get_IsStandby()`.
- `HitPointController.get_CurrentHitPoint()`, `get_DefaultHitPoint()` and `get_IsDead()`.
- `EmCommonContext.GUID`, `get_InheritID()`, `get_IsEliminated()`, `get_Status()`, position and rotation.
- The separate stored-data dictionary, which must not be confused with a live enemy controller.

It validates that the registry GUID, context GUID, controller GUID and active-list membership all refer to the same enemy. Missing controllers, zero HP, or absent active-list entries are not by themselves proof of a death event. The adapter reads twice and rejects a sample if object identities or values change during capture.

This is an excellent reference for the RT/TDB70 build family, but it is a read-only observer and a positive-HP application test, not a complete enemy multiplayer system. It explicitly leaves natural hit reactions, limbs, death, kills, drops, script side effects, bosses and two-instance verification open. We will preserve that separation: first validate stable GUID-based observation in our own runtime, then test health/event application on a single controlled enemy, and only then add authority and combat-event forwarding.

The current local probe has been extended to print registered and active enemy GUIDs, kind IDs, inherit IDs, controller presence, live state and HP. It remains read-only and provides the baseline for validating the narrow HP reconciliation described above.



The current LAN bridge has a deliberately narrow first implementation of this path: each peer sends at most 24 active, live, damageable enemies in the current room; matching uses the persistent controller `ContextGUID` plus `KindID`, `InheritID` and default HP. A peer only writes a lower positive HP value to an already-live local enemy after checking room, save GUID, active/live state, no-damage state, dead state and stable list count. HP is monotonic (never healed) and duplicate GUIDs abort matching. Zero HP/death is intentionally not applied: death callbacks, cleanup, drops and AI state still need a separately validated path. This is an experimental reconciliation layer, not authoritative combat sync.

## Campaign timeline reference (TDB 70)

The story-first reference separates cutscene observation from coordination. Its read-only timeline adapter validates `TimelineEventManager`, `TimelineContents`, `TimelinePerformance`, `MovieManager` and the current `MainFlowManager` load state. It reads the active event ID, flow ID, event state/order, timeline frame/play state, skip permission/state and movie playback. The peer protocol then coordinates a shared occurrence with explicit waiting/playing/ended phases and request/accept/decline decisions; it does not simply force a local skip. This is the model for the campaign layer: first observe the same event/checkpoint on both peers, then add a readiness barrier and host-authoritative decision. Our probe now records these timeline and scenario fields without changing them.

## Decisions for this project

1. Keep the existing direct UDP transport. Do not introduce Steam lobby or account dependencies.
2. Use RE2-specific observation hooks first. Do not mutate world state until a matching local object has been found and its identity is validated.
3. Begin with a vertical slice: a unique world pickup or door state observed on one peer, transmitted with a stable identity, applied once on the other peer, and verified on both.
4. Prefer native persistent IDs: enemy `ContextGUID`, item `ItemPositionGuid`, and door `map:folder_hash:GameObjectName`. Use position only as a guarded fallback. Validate uniqueness in runtime probe output; never use process-local object addresses as cross-PC IDs.
5. Build the story layer separately from cosmetic/player pose replication. Persistent story flags, puzzle completion, cutscene barriers, room transitions and save checkpoints need a host-authoritative event stream.
6. Do not claim campaign co-op until the same scenario has been completed on two real game instances with shared items, enemies, doors, puzzles, cutscenes and checkpoint progression.

## Immediate runtime evidence needed

The optional `re2coop_world_probe.lua` records the exact type methods/fields and a small live snapshot from the installed game build. Use its output to confirm the runtime signatures and object collections before implementing the first door/item hooks. The probe is read-only and must not be treated as a world-sync feature.
