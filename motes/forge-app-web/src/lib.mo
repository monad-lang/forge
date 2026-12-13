// forge-app-web's index: the page host. The native App, input, orbit, HUD,
// pick, pace, stick and co-op live in `motes/forge-app`; this mote is only
// the Oak/browser glue over them.

pub use lib::web {web_mount, web_dispatch, web_tick}
