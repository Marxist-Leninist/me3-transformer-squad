# Combined squad and all-faction candidate

This development candidate combines the three-slot Counts/Transformer roster with wave replacement and faction-independent native observation. It is not yet the installed release.

## Behaviour

- Slot 0 uses the frozen CNT1 Counts game policy. Slots 1 and 2 use the existing Transformer policy.
- The display names are AGI Counts, Transformer 1 and Transformer 2 while model orders are enabled. Native mode restores the kit names.
- The spawner records a positively observed owned-pawn death and replaces that slot on a later playable wave.
- A replacement keeps its policy slot. Living teammates retain the same driver, model state, rescue tasks and objective tasks.
- After the human host receives a new pawn, the spawner follows only the original local player's possessed MP pawn with the same team, world and squad.
- Counts, Transformer and rule-generated actions carry distinct provenance. Counts objectives are excluded from Transformer updates.
- Native enemy teacher observations accept verified hostile objects in the active native Horde roster. They record native wave, type, archetype, pawn class and controller class. Historical v1 records remain supported.

## Current boundaries

The enemy policy still selects from native continuation and bounded advance. Native game code supplies navigation, aiming, firing, powers and specialist animation behaviour. This candidate does not establish complete control over every enemy type.

The Counts policy is a specialised byte-count table fitted to synthetic game-feature/action examples. It is not the AGILLM-3 language model. Its 25,000 encoded inputs reproduce the fitted CNT1 decisions exactly; that is representation parity, not a gameplay win rate.

Wave replacement relies on positive death evidence. Downed pawns retain their native revival path. Missing downed markers and the reported health/shield HUD issue remain under investigation.

## Validation

The native-teacher parser suite has 17 passing checks covering v1 compatibility, v2 provenance and rejection of invalid/contaminated records. The host/slot patch has 18 passing source-semantic checks using mocked engine objects; those checks do not execute Unreal.

The final combined source must pass native compilation and an actual private-wave validation before it is described as gameplay verified. A candidate saved on disk has not necessarily been loaded by the running game.

## Reproducible source checks

From the repository root:

```sh
cd trainer
python3 -m unittest -v test_records test_records_factions
```

Compile the 35 authored classes in CompileOrder.txt against the owner's original ME3 dependencies. SourceHashes.json pins the actual class bytes. Install the v2 observer and trainer/records.py together so the emitted header and ingestion contract match.

The private game assets and native runtime diagnostics are deliberately outside this source repository.
