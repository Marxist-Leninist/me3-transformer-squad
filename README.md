# ME3 Transformer Squad

Shipping v0.6.3 source for an experimental private-co-op mod for the original 2012 PC release of Mass Effect 3. It is not a distribution of the game, a downloadable compiled mod, or a server replacement. Use your own legitimate copy of the game and your usual local build workflow.

## What is here

- `Classes/`: 34 original UnrealScript classes from the v0.6.3 source archive, including a host-side controller for three allied bots, spectator and rescue logic, a bounded Cerberus Trooper experiment, and an optional native-AI observer.
- `trainer/`: NumPy implementation, the two original baseline checkpoints, native observation parser, trainer, and artificial parser/evaluation fixtures. The ally policy has 3,509 parameters and the experimental enemy policy has 398.
- `tools/pack_model.py`: separately archived v0.4 profile export utility. It folds authored checkpoint tensors into a data-only profile; the matching shipping control actor is in `Classes/`.
- `CompileOrder.txt` and `SourceHashes.json`: v0.6.3 compilation order and SHA-256 for every shipping class.
- `objective-readers/` contains the two original companion classes, their build order notes and source hashes.

The game still provides the actors, navigation, aiming, and combat systems. The model selects from a small menu of orders and defers to existing behaviour outside the supported cases. The enemy experiment does **not** cover every faction or enemy type. The ally policy has a coarse objective action, not proven end-to-end support for all objective types. This archive is not a claim of live model training, runtime parity, or plug-and-play compatibility.

## Reproduce local checks

Install NumPy 2.2.6 in a Python 3.10+ environment and run from the repository root:

```sh
python3 -m pip install -r requirements.txt
(cd trainer && python3 -m unittest -v test_records)
python3 tools/pack_model.py --ally trainer/base/ally.json --enemy trainer/base/enemy.json --out /tmp/me3-example-profile.json
```

The test suite uses only artificial fixtures. The exporter creates a new file and refuses to replace an existing output. Nothing in these commands connects to the game, operates a live match, or reads personal logs.

The full private-wave result is still unverified. The original baseline coefficients remain unchanged.

For a local build, import the classes in the archived compile order into a compatible UnrealScript package workflow for the original PC release. Compiler dependencies and the local game assets are not in this repository. Keep game packages out of commits. Keep native observations local: a trainer receipt can contain source paths and identifiers. No player traces, compiled packages, stock assets, launchers, or credentials are included here.

Mass Effect and its game assets belong to their respective owners. This is an unofficial project, unaffiliated with EA or BioWare.
