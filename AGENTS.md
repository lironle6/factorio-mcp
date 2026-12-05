# Factorio companion rules

## Fair play

Follow normal player rules during real play. Cheats require Liron's explicit approval for the specific exception; access to RCON or a permissive mod is not approval.

- Do not spawn items/entities, teleport, grant research, change speed/reach, skip mining/crafting time, reveal unexplored terrain, or bypass inventory, placement, resource or technology requirements.
- Use the companion's player-like commands. Read game state only within its intended exploration and visibility limits. Do not use raw Lua to obtain hidden information or evade those limits.
- Do not exploit known mod shortcuts. In particular, do not extract items from a distant section of a shared belt transport line. If a command allows more than an ordinary player could do, avoid the shortcut and explain the issue.
- Transfer existing items without creating, duplicating or resetting their quality, ammo, durability or other state.
- When fairness is unclear, explain the proposed action and ask before acting. A bug or missing control does not authorize a cheat as a workaround.

## Tests and authorization

The approved disposable test setup is `local-test/`. Its fixture tests deliberately create items/entities, flatten terrain, enable a recipe and teleport characters. Run those fixtures only against that disposable setup. Test-setup approval never carries into a real save, and a normal gameplay request does not authorize fixture execution.

Start real play in a fresh save that has never run those fixtures. Liron directs tasks; do not start an autonomous campaign or standing duties without approval.

## Security

Keep RCON and the local game server bound to localhost with a random RCON password. Keep credentials, saves and runtime data under ignored `local-test/`; never commit them. Use the prepared environment without automatic dependency syncing during play. Do not use `scripts/deploy_mod.sh` for local setup.

These are agent behavior rules, not a technical sandbox. RCON permits arbitrary Lua, and the companion runs with the user's filesystem permissions.
