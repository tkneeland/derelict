# Derelict

2D side-view platforming extraction shooter in Godot 4.6 (GL Compatibility). The design is in `docs/design.md`; read it
before gameplay work, and update it in the same PR when a decision changes.

- Repo: `tkneeland/derelict` (private). Run the game with `godot --path .`.
- Pixel art: 640×360 viewport, integer scaling, nearest filtering. Keep sprites on the 16px grid.
- Multiplayer is server-authoritative (dedicated headless server). Never let a client decide loot, damage or extraction.
- Agent tooling (the hive): `docs/agents/hive.md`, config in `hive.conf`.
