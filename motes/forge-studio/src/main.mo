// Forge Studio in the browser: the three loader exports. The editor is
// `lib::app`; `forge_studio_core` holds everything that is not display.

use lib::app {studio_mount, studio_dispatch, studio_tick}

#[export "c"]
def oak_mount : IO Unit := studio_mount

#[export "c"]
def oak_dispatch_event (handler : I64) : IO Unit := studio_dispatch handler

#[export "c"]
def oak_tick : IO Unit := studio_tick

def main : IO Unit := IO.pure unit
