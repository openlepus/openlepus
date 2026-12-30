///|
fn rescue_styles(writable : Bool) -> String {
  let base =
    #|*{box-sizing:border-box}
    #|body{margin:auto;width:min(600px,(100% - 24px));background:var(--page);color:var(--text);accent-color:var(--accent);font:15px/1.55 system-ui,sans-serif;font-variant-numeric:tabular-nums;padding-bottom:max(24px,env(safe-area-inset-bottom))}
    #|header,.brand,.row{display:flex;align-items:center;justify-content:space-between;gap:8px}
    #|header{min-height:60px;border-bottom:1px solid var(--border)}
    #|@media (max-width:800px){header{position:sticky;top:0px;background:var(--page);z-index:1}button,input,a{scroll-margin-top:72px}}
    #|.brand{font-weight:720;font-size:18px;letter-spacing:calc(-55px/100)}
    #|.brand-product{color:var(--accent)}
    #|.brand img{width:30px;height:30px}
    #|@media (prefers-color-scheme:dark){.brand img{filter:brightness(0) invert(1)}
    #|}
    #|a{color:var(--accent);padding:10px 0px;min-height:44px;font-size:14px}
    #|*:focus-visible,.ui-file-picker:focus-within{outline:3px solid var(--accent);outline-offset:2px}
    #|h1,dl,p,dd{margin:0px}
    #|section{padding:20px 0px}
    #|h1{margin-top:5px;font-size:clamp(22px,5vw,27px);line-height:1.3}
    #|strong{color:var(--accent);font-size:14px}
    #|.row{border-top:1px solid var(--border);padding:12px 0px}
    #|dt,p{color:var(--sub)}
    #|dd{font-weight:600;overflow-wrap:anywhere}
    #|p{border-top:1px solid var(--border);padding:14px 0px;font-size:14px}
    #|#activity:not(*:empty){display:block;margin-top:10px;font-weight:600;color:var(--accent)}
    #|#activity:is([data-state="stale"],[data-state="interrupted"],[data-state="wrong_disk"],[data-state="update_failed"],[data-state="update_invalid"]){color:var(--warn)}
    #|#write-progress{width:100%;accent-color:var(--secondary)}
    #|button{margin-top:12px;min-height:44px;font:inherit;font-weight:600;color:var(--page);background:var(--accent);border:0;border-radius:6px;padding:9px 14px;cursor:pointer}
    #|button:disabled{background:var(--soft);color:var(--muted);cursor:default}
    #|@media (max-width:480px){button{width:100%}
    #|}
  let extra =
    #|.operation{display:grid;gap:12px;border-top:1px solid var(--border)}
    #|label:has(#approve){display:flex;align-items:center;gap:9px;min-height:44px;cursor:pointer}
    #|#approve{margin:0px;width:18px;height:18px;flex-shrink:0}
    #|.operation button{margin:0px}
    #|#update-result:empty{display:none}
  // Firmware follows the system theme and has no manual theme switch.
  let theme = match @design.theme.split_once(":root[data-theme=dark]") {
    Some((system, _)) => system.to_owned()
    None => @design.theme
  }
  theme + (if writable { base + @design.file_rules + extra } else { base })
}
