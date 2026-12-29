///|
fn power_panel(lang : @ui.Locale) -> View {
  el(
    Section,
    attrs=[Class("ui-settings-panel"), Id(PlugField("power-panel"))],
    [
      el(H2, [
        icon("activity"),
        Text(if lang is ZhCN { "电源控制" } else { "Power" }),
      ]),
    ],
  )
}

///|
fn power_styles() -> String {
  (
    #|.controls:has(.relay)>.ui-settings-panel{padding:16px 0}
    #|.controls:has(.relay)>.ui-settings-panel>dl{margin:12px 0 0}
    #|.controls .relay{margin-top:12px;display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
    #|.relay button{color:var(--accent);padding:0 12px}
    #|.relay button[hidden]{display:none}
    #|.relay small,#power-note{display:block;color:var(--muted);font-size:13px}
    #|#relay-state[data-on="yes"]{color:var(--positive)}
    #|#toggle{position:relative;padding:0;background:transparent}
    #|#toggle::before,#toggle::after{content:"";border-radius:20px}
    #|#toggle::before{width:36px;height:20px;background:var(--muted)}
    #|#toggle::after{position:absolute;width:14px;height:14px;background:var(--page);transform:translateX(-8px)}
    #|#toggle[aria-checked="true"]::before{background:var(--accent)}
    #|#toggle[aria-checked="true"]::after{transform:translateX(8px)}
    #|#toggle:enabled:hover::before{outline:3px solid var(--soft)}
    #|@media (prefers-reduced-motion:no-preference){#toggle::after{transition:transform 150ms ease}}
    #|#cancel-pin{color:var(--text);background:var(--soft);min-height:36px;min-width:72px;border-radius:8px}
    #|#unlock{width:min(320px,94vw);padding:20px}
    #|#unlock::backdrop{background:rgba(0,0,0,0.45)}
    #|#pin-form p{color:var(--muted);margin:8px 0 16px}
    #|#pin{display:grid;grid-template-columns:repeat(6,minmax(0,36px));justify-content:space-between;gap:6px}
    #|#pin input{width:100%;min-width:0;height:40px;padding:0;border:1px solid var(--border);background:var(--page);color:var(--text);border-radius:7px;text-align:center;font-size:18px}
    #|#pin input:focus{outline:2px solid var(--accent);outline-offset:0}
    #|#access{font-size:13px;color:var(--warn);margin:8px 0}
    #|.pin-actions{display:flex;align-items:center;justify-content:flex-end;gap:20px;margin-top:16px}
    #|#meter dl{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:8px 12px;margin:12px 0}
    #|#meter dd{text-align:right;font-weight:600}
    #|#meter svg{display:block;width:100%;height:90px;overflow:visible;color:var(--accent);border-bottom:1px solid var(--border);margin:10px 0 4px}
    #|#meter .meter-axis{display:flex;align-items:center;justify-content:space-between;font-size:12px;color:var(--muted)}
    #|#meter select{font:inherit;border:0;background:var(--page);color:var(--text);padding:5px 0}
  )
}
