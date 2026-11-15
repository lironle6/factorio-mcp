# Factorio 2.1.24 compatibility audit

The mod targets Factorio 2.1.24 or later in the 2.1 series. The existing
`factorio_version = "2.1"` working-tree change is retained, and the base
dependency now requires 2.1.24. No storage migration is needed for these changes.

The audit compared the official [2.0.77 runtime schema](https://lua-api.factorio.com/2.0.77/runtime-api.json)
with the [2.1.24 runtime schema](https://lua-api.factorio.com/2.1.24/runtime-api.json),
then inspected matching Lua call sites, including inherited members, changed
method signatures, enum names, and nested connection records.

| Confirmed change | Affected behavior and fix |
| --- | --- |
| `LuaRecipePrototype.category` and `LuaRecipe.category` removed; `categories` is an array | Prototype descriptions read every category. Handcraft failure diagnostics accept any matching character crafting category. |
| `LuaItemPrototype.fuel_category` replaced by `fuel_categories` | Descriptions report all categories; caretaking and car boarding match any category accepted by the burner. Existing fuel selection order and amounts are preserved. |
| `LuaEntity.fluidbox` / `LuaFluidBox` removed | Inspection and routing use `fluids_count`, `get_fluid`, and `get_fluid_box_pipe_connections`. Empty fluid stores still report `no_fluids`. Optional connection lists are handled as empty. |
| `PipeConnection.target` now refers to a `LuaEntity` | Connected pipe descriptions read `target.name`, replacing `target.owner.name`. |
| `LuaEntity.neighbours` replaced by type-specific members | Underground belt tracing, inspection, pairing diagnostics, and build-plan warnings use `underground_belt_neighbour`. |
| Crafting inventory enums unified | Inspection uses `crafter_input` / `crafter_output`; missing-ingredient analysis uses `crafter_input`. |

The response fields `category` and `fuel_category` are retained as strings so
existing Python formatting and clients keep working. Single-category output is
unchanged. Multiple recipe categories are joined with `, `; fuel categories with
`/`. New `categories` / `fuel_categories` arrays preserve the individual names.

Other schema changes reviewed did not require a code change: `LuaEntity.active`
and `minable` became read-only but this mod does not write them;
`LuaPlayer.get_alerts` still accepts the existing empty filter table;
`get_crafting_speed` can now return nil, which the existing numeric guard handles;
and the tile collision-mask fallback still reads the supported `layers` field.
Removed display-panel/group/control-behavior members have no applicable use in
this mod. No data-stage prototypes were changed.

Validation uses offline Lua tests with stubbed game objects, including strict
objects that throw on removed member access, plus Python tests using a fake
RCON server. The opt-in live test is disabled because it creates characters and
changes the world. No running server restart, RCON call, or save modification
is part of this port.

Remaining risks: offline stubs cannot establish engine-level behavior. A later
test on a disposable 2.1.24 save should exercise real fluid routing and merged
crafting-machine fluid stores, underground belt chains, and Space Age/quality
variants. Recipe descriptions and craft accounting retain their existing
approximation of probabilistic and quality-dependent outputs; the new 2.1
quality/product helper methods are not adopted here. Versions after 2.1.24
have not been audited.
