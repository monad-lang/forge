// forge-studio: a host-owned, Loom-style plugin registry.
//
// Loom mounts compile-time plugin VALUES and proves `requires` against the
// host's `provides` (motes/loom). The browser cannot load code at run time,
// so studio keeps the same contract as pure data: plugins are values the app
// links in, the host validates names/panels/tools, and `active` computes the
// requires/provides fixed point. Capabilities are registration checks, not a
// security boundary: a plugin is compiled into the same wasm module.
//
// The `Studio*` prefix avoids whole-program bare-name clashes with Loom's
// `Plugin`/`Service` and shuttle's `ToolSpec`.

use std::derive {derive_copy, derive_clone, derive_beq, derive_debug}
use std::list {List.filter}
use init::copy {Copy}
use init::clone {Clone}

/// Where a plugin's panel goes in the host's layout.
#[derive Copy Clone BEq Debug]
pub type StudioPanelSlot {
    studio_panel_left,
    studio_panel_right,
    studio_panel_bottom,
    studio_panel_toolbar
}

/// What a plugin declares it may do. The host records them; it does not use
/// them as a sandbox (see the module note).
#[derive Copy Clone BEq Debug]
pub type StudioCapability {
    studio_read_scene,
    studio_read_selection,
    studio_mutate_scene,
    studio_read_files,
    studio_network,
    studio_run_tools
}

/// A panel contribution: a stable id, a title, a slot and an order.
#[derive Copy Clone Debug]
pub struct StudioPanelSpec {
    id : String,
    title : String,
    slot : StudioPanelSlot,
    order : I64
}

pub def studio_panel (id : String) (title : String) (slot : StudioPanelSlot) (order : I64)
    : StudioPanelSpec :=
    { id := id, title := title, slot := slot, order := order : StudioPanelSpec }

pub def studio_panel_id (p : StudioPanelSpec) : String := p.id

pub def studio_panel_title (p : StudioPanelSpec) : String := p.title

pub def studio_panel_slot (p : StudioPanelSpec) : StudioPanelSlot := p.slot

pub def studio_panel_order (p : StudioPanelSpec) : I64 := p.order

/// A tool contribution. The schema is JSON text, the same shape shuttle's
/// `ToolSpec` uses, so a future native bridge can hand it to `ToolRegistry`.
#[derive Copy Clone Debug]
pub struct StudioToolSpec {
    name : String,
    description : String,
    schema : String
}

pub def studio_tool (name : String) (description : String) (schema : String) : StudioToolSpec :=
    { name := name, description := description, schema := schema : StudioToolSpec }

pub def studio_tool_name (t : StudioToolSpec) : String := t.name

pub def studio_tool_description (t : StudioToolSpec) : String := t.description

pub def studio_tool_schema (t : StudioToolSpec) : String := t.schema

/// A plugin: metadata, the services it needs and provides, and its panels
/// and tools. `Copy` (identity: persistent lists).
pub struct StudioPlugin {
    name : String,
    version : String,
    requires : List String,
    provides : List String,
    capabilities : List StudioCapability,
    panels : List StudioPanelSpec,
    tools : List StudioToolSpec
}

pub instance Copy StudioPlugin {
    def copy (p : StudioPlugin) : Pair StudioPlugin StudioPlugin := Pair.pair p p
}

pub def studio_plugin (name : String) (version : String) (requires : List String)
    (provides : List String) (capabilities : List StudioCapability)
    (panels : List StudioPanelSpec) (tools : List StudioToolSpec) : StudioPlugin :=
    { name := name, version := version, requires := requires, provides := provides,
      capabilities := capabilities, panels := panels, tools := tools : StudioPlugin }

pub def studio_plugin_name (p : StudioPlugin) : String := p.name

pub def studio_plugin_version (p : StudioPlugin) : String := p.version

pub def studio_plugin_requires (p : StudioPlugin) : List String := p.requires

pub def studio_plugin_provides (p : StudioPlugin) : List String := p.provides

pub def studio_plugin_capabilities (p : StudioPlugin) : List StudioCapability := p.capabilities

pub def studio_plugin_panels (p : StudioPlugin) : List StudioPanelSpec := p.panels

pub def studio_plugin_tools (p : StudioPlugin) : List StudioToolSpec := p.tools

/// The host's registry: the services it provides, the linked plugins and the
/// ones the user enabled. `Copy` (identity: persistent lists).
pub struct StudioRegistry {
    base : List String,
    plugins : List StudioPlugin,
    enabled : List String
}

pub instance Copy StudioRegistry {
    def copy (r : StudioRegistry) : Pair StudioRegistry StudioRegistry := Pair.pair r r
}

pub def studio_registry_empty (base : List String) : StudioRegistry :=
    { base := base, plugins := List.empty, enabled := List.empty : StudioRegistry }

pub def studio_registry_base (r : StudioRegistry) : List String := r.base

pub def studio_registry_plugins (r : StudioRegistry) : List StudioPlugin := r.plugins

pub def studio_registry_enabled (r : StudioRegistry) (name : String) : Bool :=
    contains_str r.enabled name

// ── Small helpers ───────────────────────────────────────────────────

#[terminating]
def contains_str (xs : List String) (x : String) : Bool :=
    match xs {
        List.empty => false,
        List.cons h rest => if h == x then true else contains_str rest x
    }

#[terminating]
def contains_cap (xs : List StudioCapability) (c : StudioCapability) : Bool :=
    match xs {
        List.empty => false,
        List.cons h rest => if h == c then true else contains_cap rest c
    }

#[terminating]
def plugin_named (ps : List StudioPlugin) (name : String) : Option StudioPlugin :=
    match ps {
        List.empty => Option.none,
        List.cons p rest => if p.name == name then Option.some p else plugin_named rest name
    }

#[terminating]
def self_requires (reqs : List String) (provides : Shared (List String)) : Bool :=
    match reqs {
        List.empty => false,
        List.cons r rest =>
            (Shared.read provides (fn ps => contains_str ps r)) || self_requires rest provides
    }

#[terminating]
def panel_ids (ps : List StudioPlugin) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => panel_ids rest (panel_ids_of p.panels acc)
    }

#[terminating]
def panel_ids_of (ps : List StudioPanelSpec) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => panel_ids_of rest (List.cons p.id acc)
    }

#[terminating]
def tool_ids (ps : List StudioPlugin) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => tool_ids rest (tool_names_of p.tools acc)
    }

#[terminating]
def tool_names_of (ts : List StudioToolSpec) (acc : List String) : List String :=
    match ts {
        List.empty => acc,
        List.cons t rest => tool_names_of rest (List.cons t.name acc)
    }

/// Every id is absent from `taken` and from the ids before it.
#[terminating]
def no_clash (ids : List String) (taken : List String) : Bool :=
    match ids {
        List.empty => true,
        List.cons x rest =>
            match Clone.clone taken {
                Pair.pair taken_check taken_extend =>
                    if contains_str taken_check x then false
                    else no_clash rest (List.cons x taken_extend)
            }
    }

// ── Registration ────────────────────────────────────────────────────

pub def studio_registry_add (r : StudioRegistry) (p : StudioPlugin)
    : Result String StudioRegistry :=
    if String.is_empty p.name
    then Result.err "a plugin needs a name"
    else if String.is_empty p.version
    then Result.err "a plugin needs a version"
    else if (match plugin_named r.plugins p.name { Option.some _ => true, Option.none => false })
    then Result.err (String.concat "duplicate plugin " p.name)
    else if self_requires p.requires (Shared.of p.provides)
    then Result.err "a plugin requires a service it provides itself"
    else if Bool.not (no_clash (panel_ids_of p.panels List.empty) (panel_ids r.plugins List.empty))
    then Result.err "duplicate panel id"
    else if Bool.not (no_clash (tool_names_of p.tools List.empty) (tool_ids r.plugins List.empty))
    then Result.err "duplicate tool name"
    else Result.ok { r with plugins := List.append r.plugins [p] }

pub def studio_registry_enable (r : StudioRegistry) (name : String) : StudioRegistry :=
    if contains_str r.enabled name
    then r
    else { r with enabled := List.cons name r.enabled }

pub def studio_registry_disable (r : StudioRegistry) (name : String) : StudioRegistry :=
    { r with enabled := without r.enabled name }

#[terminating]
def without (xs : List String) (x : String) : List String :=
    match xs {
        List.empty => List.empty,
        List.cons h rest =>
            if h == x then without rest x else List.cons h (without rest x)
    }

// ── The requires/provides fixed point ───────────────────────────────

#[terminating]
def all_met (reqs : List String) (served : Shared (List String)) : Bool :=
    match reqs {
        List.empty => true,
        List.cons r rest =>
            (Shared.read served (fn ss => contains_str ss r)) && all_met rest served
    }

#[terminating]
def add_provides (ps : List String) (served : List String) : List String :=
    match ps {
        List.empty => served,
        List.cons p rest => add_provides rest (List.cons p served)
    }

#[terminating]
def pass (ps : Shared (List StudioPlugin)) (n : I64) (i : I64)
    (enabled : Shared (List String)) (served : List String) (acc : List StudioPlugin)
    : Pair (List StudioPlugin) (List String) :=
    if i >= n
    then Pair.pair acc served
    else
        match (Shared.read ps (fn ps_list => List.get i ps_list)) {
            Option.none => pass ps n (i + 1) enabled served acc,
            Option.some p0 =>
                let p : StudioPlugin := p0 in
                let is_enabled : Bool := Shared.read enabled (fn es => contains_str es p.name) in
                match Clone.clone served {
                    Pair.pair served_check served_pass =>
                        let met : Bool := all_met p.requires (Shared.of served_check) in
                        if is_enabled && met
                        then pass ps n (i + 1) enabled (add_provides p.provides served_pass) (List.cons p acc)
                        else pass ps n (i + 1) enabled served_pass acc
                }
        }

#[terminating]
def settle (ps : Shared (List StudioPlugin)) (n : I64) (enabled : Shared (List String))
    (served : List String) (round : I64) (last : List StudioPlugin) : List StudioPlugin :=
    if round > 16 then last
    else
        match Clone.clone served {
            Pair.pair served_len served_pass =>
                let len0 : I64 := List.length served_len in
                let r := pass ps n 0 enabled served_pass List.empty in
                match r {
                    Pair.pair active served2 =>
                        match Clone.clone served2 {
                            Pair.pair served2_len served2_next =>
                                let len2 : I64 := List.length served2_len in
                                if len2 <= len0 then active
                                else settle ps n enabled served2_next (round + 1) active
                        }
                }
        }

/// The enabled plugins whose requires are all served (base plus active
/// plugins' provides), in activation order.
pub def studio_registry_active (r : StudioRegistry) : List StudioPlugin :=
    let ps : Shared (List StudioPlugin) := Shared.of r.plugins in
    let n : I64 := Shared.read ps (fn ps_list => List.length ps_list) in
    settle ps n (Shared.of r.enabled) r.base 0 List.empty

#[terminating]
def missing_req (reqs : List String) (served : Shared (List String)) (acc : List String)
    : List String :=
    match reqs {
        List.empty => acc,
        List.cons r rest =>
            if (Shared.read served (fn ss => contains_str ss r))
            then missing_req rest served acc
            else missing_req rest served (List.cons r acc)
    }

#[terminating]
def served_of (ps : List StudioPlugin) (acc : List String) : List String :=
    match ps {
        List.empty => acc,
        List.cons p rest => served_of rest (add_provides p.provides acc)
    }

#[terminating]
def missing_go (ps : List StudioPlugin) (served : Shared (List String))
    (active : Shared (List String)) (acc : List (Pair String (List String)))
    : List (Pair String (List String)) :=
    match ps {
        List.empty => List.reverse acc,
        List.cons p rest =>
            if (Shared.read active (fn as => contains_str as p.name))
            then missing_go rest served active acc
            else
                let miss : List String := missing_req p.requires served List.empty in
                match Clone.clone miss {
                    Pair.pair miss_len miss_pair =>
                        if List.length miss_len == 0
                        then missing_go rest served active acc
                        else missing_go rest served active (List.cons (Pair.pair p.name miss_pair) acc)
                }
    }

/// Enabled plugins that did not activate, and the services they still need.
pub def studio_registry_missing (r : StudioRegistry)
    : List (Pair String (List String)) :=
    let active : List StudioPlugin := studio_registry_active r in
    let active_s : Shared (List StudioPlugin) := Shared.of active in
    let served : List String := Shared.read active_s (fn as => served_of as r.base) in
    let names : List String := Shared.read active_s (fn as => List.map (fn (p : StudioPlugin) => p.name) as) in
    let enabled : List StudioPlugin :=
        List.filter (fn (p : StudioPlugin) => contains_str r.enabled p.name) r.plugins in
    missing_go enabled (Shared.of served) (Shared.of names) List.empty

// ── Contributions ───────────────────────────────────────────────────

#[terminating]
def panel_rows (plugin : String) (ps : List StudioPanelSpec) (slot : StudioPanelSlot)
    (acc : List (Pair String StudioPanelSpec)) : List (Pair String StudioPanelSpec) :=
    match ps {
        List.empty => acc,
        List.cons p rest =>
            if p.slot == slot
            then panel_rows plugin rest slot (List.cons (Pair.pair plugin p) acc)
            else panel_rows plugin rest slot acc
    }

#[terminating]
def panels_go (ps : List StudioPlugin) (slot : StudioPanelSlot)
    (acc : List (Pair String StudioPanelSpec)) : List (Pair String StudioPanelSpec) :=
    match ps {
        List.empty => List.reverse acc,
        List.cons p rest => panels_go rest slot (panel_rows p.name p.panels slot acc)
    }

pub def studio_registry_panels (r : StudioRegistry) (slot : StudioPanelSlot)
    : List (Pair String StudioPanelSpec) :=
    panels_go (studio_registry_active r) slot List.empty

#[terminating]
def tools_go (ps : List StudioPlugin) (acc : List StudioToolSpec) : List StudioToolSpec :=
    match ps {
        List.empty => List.reverse acc,
        List.cons p rest => tools_go rest (List.append acc p.tools)
    }

pub def studio_registry_tools (r : StudioRegistry) : List StudioToolSpec :=
    tools_go (studio_registry_active r) List.empty

#[terminating]
def tool_in (ts : List StudioToolSpec) (name : String) : Option StudioToolSpec :=
    match ts {
        List.empty => Option.none,
        List.cons t rest => if t.name == name then Option.some t else tool_in rest name
    }

pub def studio_registry_tool (r : StudioRegistry) (name : String) : Option StudioToolSpec :=
    tool_in (studio_registry_tools r) name

#[terminating]
def caps_go (ps : List StudioPlugin) (acc : List StudioCapability) : List StudioCapability :=
    match ps {
        List.empty => List.reverse acc,
        List.cons p rest => caps_go rest (List.append acc p.capabilities)
    }

pub def studio_registry_capabilities (r : StudioRegistry) : List StudioCapability :=
    caps_go (studio_registry_active r) List.empty

pub def studio_registry_allows (r : StudioRegistry) (c : StudioCapability) : Bool :=
    contains_cap (studio_registry_capabilities r) c
