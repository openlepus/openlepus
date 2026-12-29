///|
extern "js" fn mount_relay(html : String, select : (Int32) -> Unit) -> Unit =
  #|(html,select)=>{
  #| document.getElementById('resources').open=true
  #| document.getElementById('power-panel').insertAdjacentHTML('beforeend',html)
  #| document.getElementById('metric').onchange=e=>select(e.target.selectedIndex)
  #|}

///|
fn mount_power() -> Unit {
  let mut digits = ""
  for i in 0..<6 {
    let n = i + 1
    let label = t("PIN digit \{n} of 6", "PIN 第 \{n} 位，共 6 位")
    digits += "<input data-l-aria-label=\"PIN 第 \{n} 位，共 6 位\" aria-label=\"\{label}\" inputmode=\"numeric\" pattern=\"[0-9]\" maxlength=\"1\" required type=\"password\" autocomplete=\"off\">"
  }
  let relay = "<div class=\"relay\"><div><strong id=\"relay-state\">—</strong><small id=\"relay-kind\">" +
    t("Mock relay", "模拟继电器") +
    "</small></div><button id=\"cycle\" data-l-0=\"断电 1 秒后恢复\" disabled>" +
    t("Cycle for 1 s", "断电 1 秒后恢复") +
    "</button><button id=\"toggle\" data-l-aria-label=\"电源输出\" role=\"switch\" aria-checked=\"false\" aria-describedby=\"relay-state relay-kind\" aria-label=\"" +
    t("Power output", "电源输出") +
    "\" disabled></button></div>" +
    "<dialog id=\"unlock\" aria-labelledby=\"pin-title\"><form id=\"pin-form\"><h2 id=\"pin-title\"></h2><p id=\"pin-hint\"></p><div id=\"pin\" dir=\"ltr\">" +
    digits +
    "</div>" +
    "<div id=\"access\" role=\"alert\"></div><div class=\"pin-actions\"><button type=\"button\" id=\"cancel-pin\" data-l-0=\"取消\">" +
    t("Cancel", "取消") +
    "</button></div></form></dialog><small id=\"power-note\" role=\"status\"></small>"

  let meter =
    #|<div id="meter" hidden><dl>
    #|<dt data-l-0="实时功率">Active power</dt><dd id="mw">—</dd>
    #|<dt data-l-0="线路电压">Line voltage</dt><dd id="mv">—</dd>
    #|<dt data-l-0="电流">Current</dt><dd id="ma">—</dd>
    #|<dt data-l-0="本次启动用电量（估算）">Energy since boot (est.)</dt><dd id="mwh">—</dd>
    #|</dl><div class="meter-axis"><select id="metric" aria-label="Chart metric" data-l-aria-label="图表指标">
    #|<option data-l-0="功率">Power</option><option data-l-0="电压">Voltage</option><option data-l-0="电流">Current</option></select>
    #|<span id="range">—</span></div>
    #|<svg viewBox="0 0 1000 200" preserveAspectRatio="none" aria-hidden="true">
    #|<path d="M0 100H1000" stroke="currentColor" opacity=".18" vector-effect="non-scaling-stroke"/>
    #|<path id="meter-fill" fill="currentColor" opacity=".09"/>
    #|<path id="meter-line" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" vector-effect="non-scaling-stroke"/></svg>
    #|<div class="meter-axis"><span>−60 s</span><span data-l-0="现在">Now</span></div></div>
  mount_relay(relay + meter, i => {
    metric.val = i
    draw_meter()
  })
}

///|
extern "js" fn bind_relay(paint : (Int32, Int32, Int32) -> Unit) -> Unit =
  #|paint => {
  #| const el = id => document.getElementById(id)
  #| const dlg=el('unlock'), pins=Array.from(el('pin').children)
  #| const t=(en,cn)=>document.documentElement.lang.startsWith('zh')?cn:en
  #| const note=el('power-note'), error=el('access')
  #| const clearPin=()=>{for(const p of pins)p.value=''}
  #| const focusDigit=i=>{pins[i].focus();pins[i].select()}
  #| pins.forEach((p,i)=>{
  #|   p.onfocus=()=>p.select()
  #|   p.oninput=()=>{
  #|     p.value=p.value.replace(/[^0-9]/g,'')
  #|     if(p.value && i<5)focusDigit(i+1)
  #|     verify()
  #|   }
  #|   p.onkeydown=e=>{
  #|     if(e.key==='Backspace' && !p.value && i>0){
  #|       e.preventDefault();pins[i-1].value='';focusDigit(i-1)
  #|     }else if(e.key==='ArrowLeft' && i>0){e.preventDefault();focusDigit(i-1)}
  #|     else if(e.key==='ArrowRight' && i<5){e.preventDefault();focusDigit(i+1)}
  #|   }
  #|   p.onpaste=e=>{
  #|     e.preventDefault()
  #|     const text=e.clipboardData.getData('text').trim()
  #|     if(!/^[0-9]{1,6}$/.test(text))return
  #|     const start=text.length===6?0:i
  #|     if(start+text.length>6)return
  #|     for(let j=0;j<text.length;j++)pins[start+j].value=text[j]
  #|     focusDigit(Math.min(5,start+text.length))
  #|     verify()
  #|   }
  #| })
  #| let revision=0,token='',pending=null,app
  #| const guarded=()=>el('cycle').hidden
  #| function promptPin(){
  #|     pending={wasOn:el('toggle').getAttribute('aria-checked')==='true'}
  #|     for(const p of pins)p.disabled=false
  #|     el('pin-hint').textContent=pending.wasOn?t('Enter the 6-digit PIN to turn off immediately.','输入 6 位 PIN，验证通过后立即关闭电源。'):t('Enter the 6-digit PIN to turn on immediately.','输入 6 位 PIN，验证通过后立即开启电源。')
  #|     el('pin-title').textContent=el('toggle').title+t(' · Power control',' · 电源控制')
  #|     dlg.showModal();focusDigit(0)
  #| }
  #| const send=(path,value)=>fetch(path,{method:'POST',headers:value?{'X-OpenLepus-Power':value}:{},redirect:'error',signal:AbortSignal.timeout(4000)})
  #| const forget=()=>{token='';pending=null;clearPin();dlg.close()}
  #| addEventListener('pagehide',forget)
  #| el('cancel-pin').onclick=()=>dlg.close()
  #| dlg.onclose=()=>{pending=null;clearPin();error.textContent=''}
  #| el('pin-form').onsubmit=e=>e.preventDefault()
  #| const apply=intent=>{
  #|   if(!dlg.open || !intent?.key || pending!==intent)return
  #|   dlg.close()
  #|   if(el('toggle').disabled || intent.wasOn!==(el('toggle').getAttribute('aria-checked')==='true')){
  #|     note.textContent=t('State changed. Check before switching.','状态已变化，请核对后重新操作。')
  #|     return
  #|   }
  #|   token=intent.key
  #|   app.command(0)
  #| }
  #| async function verify(){
  #|   const intent=pending
  #|   if(!intent || intent.busy || !pins.every(p=>/^[0-9]$/.test(p.value)))return
  #|   intent.busy=true
  #|   error.textContent=t('Verifying…','正在验证…')
  #|   try{
  #|     const request=send('/unlock',pins.map(p=>p.value).join(''))
  #|     clearPin()
  #|     for(const p of pins)p.disabled=true
  #|     const r=await request
  #|     const key=await r.text()
  #|     if(!dlg.open || pending!==intent)return
  #|     if(!r.ok || !/^[a-f0-9]{32}$/.test(key)){
  #|       error.textContent=r.status===429?t('Too many attempts. Wait 60 seconds.','尝试次数过多，请等待 60 秒。'):t('Incorrect PIN','PIN 不正确')
  #|       return
  #|     }
  #|     intent.key=key
  #|     apply(intent)
  #|   }catch{
  #|     if(pending===intent)error.textContent=t('Unable to verify','无法验证，请检查连接')
  #|   }finally{
  #|     if(dlg.open && pending===intent && !intent.key){
  #|       intent.busy=false
  #|       for(const p of pins)p.disabled=false
  #|       focusDigit(0)
  #|     }
  #|   }
  #| }
  #| WebAssembly.instantiateStreaming(fetch('/ui.wasm'), {ui:{
  #|   paint,
  #|   async post(op) {
  #|     revision++
  #|     try {
  #|       const r=await send(['/off','/on','/cycle'][op],token)
  #|       if(r.status===403 && guarded() && op<2){
  #|         token=''
  #|         const current=await fetch('/state',{signal:AbortSignal.timeout(4000)})
  #|         if(!current.ok)throw Error()
  #|         const state=(await current.json()).on
  #|         if(state!==0 && state!==1)throw Error()
  #|         app.observe(state,1)
  #|         if(state!==op)promptPin()
  #|         return
  #|       }
  #|       if(!r.ok) throw Error()
  #|       note.textContent=''
  #|       const state=(await r.json()).on
  #|       revision++;app.observe(state,1)
  #|     } catch {note.textContent=t('Check output before retrying','操作未确认，请先核对输出');app.observe(-1,1)}
  #|   }
  #| }}).then(({instance})=>{
  #|   app=instance.exports
  #|   el('toggle').onclick=()=>{
  #|     if(!guarded() || token)return app.command(0)
  #|     promptPin()
  #|   }
  #|   el('cycle').onclick=()=>app.command(1)
  #|   const feed=new EventSource('/events')
  #|   feed.onmessage=e=>{revision++;app.observe(JSON.parse(e.data).on,0)}
  #|   // Only one event stream fits on the device. Other tabs can still read state.
  #|   feed.onerror=()=>{
  #|     feed.close()
  #|     app.observe(-1,0)
  #|     async function read(){
  #|       const start=revision
  #|       try{
  #|         const r=await fetch('/state',{signal:AbortSignal.timeout(3000)})
  #|         const state=r.ok?(await r.json()).on:-1
  #|         if(start===revision)app.observe(state===0||state===1?state:-1,0)
  #|       }catch{if(start===revision)app.observe(-1,0)}
  #|       setTimeout(read,1500)
  #|     }
  #|     read()
  #|   }
  #| }).catch(()=>paint(0,0,1))
  #|}
