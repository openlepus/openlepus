///|
pub const WAN_HEADING = ".ui-port:has(#wan-ip) h2"

///|
/// Attach a warning to the visible heading even if the details are closed.
pub extern "js" fn panel_warning(selector : String, reason : String) -> Unit =
  #|(selector,reason)=>{
  #| const node=document.querySelector(selector)
  #| if(!node)return
  #| if(reason){
  #|   node.setAttribute('aria-description',reason)
  #|   if(node.tagName==='H2')node.tabIndex=0
  #| }else{
  #|   node.removeAttribute('aria-description')
  #|   if(node.tagName==='H2')node.removeAttribute('tabindex')
  #| }
  #|}
