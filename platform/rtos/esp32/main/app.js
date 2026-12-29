// The router renderer provides markup, styles, icons and locale pairs.
// This adapter binds the smaller firmware snapshot and the Wasm-GC relay.
const el = id => document.getElementById(id)
const text = (id, value) => { el(id).textContent = value }
const zh = (localStorage.lang || navigator.language).startsWith('zh')
const t = (en, cn) => zh ? cn : en
if (zh) {
  document.documentElement.lang = 'zh-CN'
  for (const node of document.querySelectorAll('*')) {
    for (const a of node.attributes) {
      if (!a.name.startsWith('data-l-')) continue
      const key = a.name.slice(7)
      if (/^\d+$/.test(key)) node.childNodes[+key].textContent = a.value
      else node.setAttribute(key, a.value)
    }
  }
}
el('language').onclick = () => { localStorage.lang = t('zh', 'en'); location.reload() }
function theme(value) {
  document.documentElement.dataset.theme = value
  el('theme').setAttribute('aria-pressed', value === 'dark')
}
theme(localStorage.theme || (matchMedia('(prefers-color-scheme:dark)').matches ? 'dark' : 'light'))
el('theme').onclick = () => theme(localStorage.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark')
const row = (label, id) => '<dt>'+label+'</dt><dd id="'+id+'">—</dd>'
const section = (icon, title, body) => '<section class="ui-settings-panel"><h2><svg width="20" height="20" class="ui-icon" fill="none" stroke="currentColor" stroke-width="2"><use href="/icons.svg#'+icon+'"/></svg>'+title+'</h2>'+body+'</section>'
const dl = html => '<dl>'+html+'</dl>'
const controls = document.querySelector('.controls')
controls.insertAdjacentHTML('beforeend', section('activity', t('Power','电源控制'),
  '<div class="relay"><span>'+t('Mock relay','模拟继电器')+'</span><button id="cycle" disabled>'+t('Cycle for 1 s','断电 1 秒后恢复')+'</button><button id="toggle" disabled>—</button></div>')+
  section('wifi',t('Network','网络'),dl(row(t('Interface','接口'),'iface')+row(t('Profile','工作模式'),'profile'))))
document.querySelector('.network-details').innerHTML =
  section('shield-check',t('Network diagnostics','网络诊断'),dl(row(t('Management IP','管理地址'),'management')+row(t('Gateway','网关'),'gateway'))) +
  section('globe',t('DNS service','DNS 服务'),dl(row(t('Local record','本地记录'),'record')+row(t('Replies generated','已生成应答'),'answers'))) +
  section('monitor', t('DHCP leases','DHCP 租约'),dl(row(t('Client','客户端'),'client')+row(t('Address pool','地址池'),'pool')+row(t('Active leases','有效租约'),'leases')))
document.querySelector('.network .ui-evidence').remove()
const help = el('help').querySelectorAll('p')
help[0].textContent = t('STA counts this device only. Lab links exclude management traffic. The relay is simulated.', 'STA 仅统计本机收发。实验链路不含管理流量。继电器为模拟设备。')
help[1].textContent = t('Rates use successive byte counters. Pause to inspect up to 60 seconds of samples.', '速率由相邻两次采样的字节差和时间差计算。暂停后可查看最近 60 秒内的样本。')
el('resources').open = true
el('resources').querySelector('summary').firstChild.textContent = t('Heap used','堆内存已用')
el('available').parentNode.insertAdjacentHTML('beforeend',row(t('Minimum since ready','就绪后最低可用'),'low')+row(t('Largest free block','最大连续空闲块'),'largest'))
el('hostname').parentNode.previousElementSibling.textContent = t('Processor','处理器')
el('copy').remove()
el('kernel-info').insertAdjacentHTML('afterend',row('Flash','flash')+row('ESP-IDF','idf'))
const off = t('Off','已关闭')
const kib = n => (n/1024).toFixed(1)+' KiB'
const plot = el('traffic-plot')
let last, paused = false
const samples = []
function clearPlot() {
  samples.length = 0
  for (const name of ['download','upload']) {
    text(name+'-rate','—')
    text(name+'-unit','')
    for (const part of ['area','line']) el(name+'-'+part).removeAttribute('d')
  }
  plot.dataset.points = 0
  text('traffic-empty',t('Waiting for samples','等待采样'))
  text('traffic-scale','')
  text('traffic-when','')
}
function draw(index) {
  const point = samples[index]
  if (!point) return
  plot.setAttribute('aria-valuenow',index)
  plot.setAttribute('aria-valuemax',samples.length-1)
  plot.setAttribute('aria-valuetext',point.download.toFixed(1)+' / '+point.upload.toFixed(1)+' kbps')
  text('traffic-when',point.when)
  for (const key of ['download','upload']) {
    text(key+'-rate',point[key].toFixed(1))
    text(key+'-unit','kbps')
  }
}
el('traffic-pause').disabled = false
el('traffic-pause').onclick = () => {
  paused = !paused
  el('traffic-pause').dataset.state = paused ? 'held' : 'live'
  if (!paused) { last = null; clearPlot() }
}
plot.onkeydown = e => {
  let i = +plot.getAttribute('aria-valuenow')
  const target = {Home:0,End:samples.length-1,ArrowLeft:i-1,ArrowRight:i+1}[e.key]
  if (target === undefined) return
  e.preventDefault()
  if (!paused) el('traffic-pause').click()
  draw(target)
}
plot.onclick = e => {
  if (!paused) el('traffic-pause').click()
  plot.onpointermove(e)
}
plot.onpointermove = e => {
  if (paused) draw(Math.round((e.clientX-plot.getBoundingClientRect().left)/plot.clientWidth*(samples.length-1)))
}
function sample(h, i) {
  if (paused) return
  const prev = last
  last = h
  if (!prev || prev.ms >= h.ms || h.ms-prev.ms > 5000 || h.rx[i]<prev.rx[i] || h.tx[i]<prev.tx[i]) return clearPlot()
  const rate = k => (h[k][i]-prev[k][i])*8/(h.ms-prev.ms)
  samples.push({when:new Date().toLocaleTimeString(), ms:h.ms, download:rate('rx'),upload:rate('tx')})
  while (samples.length>61 || samples[0].ms<h.ms-60000) samples.shift()
  const max = Math.ceil(Math.max(1,...samples.map(p=>Math.max(p.download,p.upload))))
  text('traffic-scale',max+' kbps')
  const span = Math.round((h.ms-samples[0].ms)/1000)
  text('traffic-span',span+' s')
  text('traffic-empty','')
  plot.dataset.points = samples.length
  for (const key of ['download','upload']) {
    const path = samples.map((p,j)=>(j?'L':'M')+(1000*j/Math.max(1,samples.length-1))+' '+(200-200*p[key]/max)).join(' ')
    el(key+'-line').setAttribute('d',path)
    el(key+'-area').setAttribute('d',path+' L1000 200 H0 Z')
  }
  draw(samples.length-1)
}
function display(h) {
  const sta=h.profile===0, setup=h.profile===1, lab=h.profile===2
  const flow=i=>t('RX ','接收 ')+kib(h.rx[i])+t(' · TX ',' · 发送 ')+kib(h.tx[i])
  const up=sta?h.ip!=='0.0.0.0':!!h.wan
  const used=h.heap_bytes-h.free_bytes
  const values={
    hostname:(h.arch==='riscv'?'RISC-V':h.arch)+' · '+h.cores+t(' core',' 核')+' · '+h.cpu_hz/1e6+' MHz',
    'hardware-info':h.chip.toUpperCase().replace('ESP32C','ESP32-C')+(h.guest?' · QEMU':''),
    'kernel-info':'FreeRTOS '+h.kernel, idf:h.idf,
    flash:h.flash_bytes?h.flash_bytes/1048576+' MiB'+(h.guest?t(' virtual',' 虚拟'):''):'—',
    uptime:[Math.floor(h.uptime_s/3600),Math.floor(h.uptime_s/60)%60,h.uptime_s%60].map(x=>String(x).padStart(2,'0')).join(':'),
    used:kib(used),total:kib(h.heap_bytes),percent:Math.round(used/h.heap_bytes*100)+'%',
    available:kib(h.free_bytes),low:kib(h.low_bytes),largest:kib(h.largest_bytes),
    iface:h.guest?(sta?'OpenETH':t('Virtual IP links','虚拟 IP 链路')):'Wi-Fi',
    profile:['STA',t('Setup AP','配网 AP'),t('Router lab','实验路由')][h.profile],
    management:h.ip,gateway:h.gateway==='0.0.0.0'?'—':h.gateway,
    'wan-link':setup?off:up?t('Connected','已连接'):t('No address','未获取地址'),
    'wan-ip':up?(sta?h.ip:'198.51.100.10'):'—','wan-flow':setup?'':flow(lab?2:0),
    'lan-link':sta?off:h.guest?t('Virtual','虚拟链路'):'AP',
    'lan-ip':sta?'—':'192.0.2.1','lan-flow':sta?'':flow(h.guest?1:0),
    client:setup?off:up?t('Bound','已获取地址'):t('Waiting','等待租约'),
    pool:sta?off:'192.0.2.100 – 192.0.2.103',leases:sta?'—':h.leases+' / 4',
    record:sta?off:'plug.test → 192.0.2.1',answers:sta?'—':h.answers,
    updated:new Date().toLocaleTimeString()
  }
  for (const [id,v] of Object.entries(values)) text(id,v)
  el('bar').hidden=false
  el('bar').value=used/h.heap_bytes
  el('traffic-title').lastChild.textContent=sta?t('Device traffic','本机流量'):setup?t('LAN traffic','LAN 流量'):t('Virtual WAN traffic','虚拟 WAN 流量')
  document.querySelector('.system-info>p').textContent='OpenLepus OS'+(h.guest?t(' · C2 heap model',' · C2 堆内存模型'):'')
  sample(h,sta||!h.guest?0:setup?1:2)
}
async function poll() {
  try {
    const response=await fetch('/hardware',{signal:AbortSignal.timeout(4000)})
    if(!response.ok) throw Error()
    display(await response.json())
  } catch {
    text('updated',t('Last sample stale · retrying','数据已过期，重试中'))
    last=null
    clearPlot()
  }
  setTimeout(poll,1000)
}
poll()
const {instance:{exports:app}}=await WebAssembly.instantiateStreaming(fetch('/ui.wasm'),{ui:{
  paint(s,c,b){
    el('toggle').textContent=c?(s?t('On','已开启'):t('Off','已关闭')):t('Unknown','未知')
    el('toggle').className=c&&s?'on':''
    text('feedback',c?'':t('Reconnecting','重新连接中'))
    el('status').dataset.state=c?'fresh':'stale'
    el('cycle').disabled=el('toggle').disabled=!c||!!b
  },
  async post(op){
    try{
      const r=await fetch(['/off','/on','/cycle'][op],{method:'POST'})
      if(!r.ok) throw Error()
      app.observe((await r.json()).on,1)
    }catch{app.observe(-1,1)}
  }
}})
el('toggle').onclick=()=>app.command(0)
el('cycle').onclick=()=>app.command(1)
const feed=new EventSource('/events')
feed.onmessage=e=>app.observe(JSON.parse(e.data).on,0)
feed.onerror=()=>app.observe(-1,0)
