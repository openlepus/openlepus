const $ = id => document.getElementById(id)
const all = selector => [...document.querySelectorAll(selector)]
const root = document.documentElement
const active = document.body.dataset.active
let english = false, stacked = false, wide = false, timer
const local = (zh, en) => english ? en : zh
const style = node => getComputedStyle(node)

function syncColors() {
  for (const button of all('[data-copy]')) {
    const rgb = style(button.firstElementChild).backgroundColor.match(/\d+/g)
    const hex = '#' + rgb.slice(0,3).map(n => (+n).toString(16).padStart(2, '0')).join('').toUpperCase()
    button.lastElementChild.lastElementChild.textContent = hex
    button.title = local('复制 ', 'Copy ') + hex
    button.onclick = async () => {
      try {
        await navigator.clipboard.writeText(hex)
        $('toast').textContent = local('已复制 ', 'Copied ') + hex
        $('toast').hidden = false
        clearTimeout(timer)
        timer = setTimeout(() => $('toast').hidden = true, 1800)
      } catch {
        prompt(local('复制色值', 'Copy hex value'), hex)
      }
    }
  }
}
function theme(dark) {
  root.dataset.theme = dark ? 'dark' : 'light'
  $('sun').hidden = !dark
  $('moon').hidden = dark
  $('theme').title = dark ? local('切换浅色','Light theme') : local('切换深色','Dark theme')
  $('theme').setAttribute('aria-label',$('theme').title)
  syncColors()
}
function expand(show) {
  $('extra').hidden = !show
  $('all').setAttribute('aria-expanded', String(show))
  $('all').firstElementChild.textContent = show ? local('收起色彩','Show less') : local('全部色彩','All colors')
}
function menu(show) {
  $('rail').classList.toggle(document.body.dataset.open,show)
  $('menu').setAttribute('aria-expanded',String(show))
}
function layout() {
  const el = $('example')
  el.className = (stacked ? el.dataset.stack : el.dataset.row) + ' ' + (wide ? el.dataset.wide : el.dataset.tight)
  $('axis').textContent = stacked ? local('切换为横排','Use row') : local('切换为纵排','Use stack')
  $('gap').textContent = wide ? local('紧凑间距','Tight gap') : local('宽松间距','Wide gap')
  $('snippet').textContent = '[..@primitives.' + (stacked ? 'stack' : 'row, FlexWrap(Wrap)') + ', ' + (wide ? 'Gap([Px(@tokens.SECTION_GAP)])' : '@primitives.tight') + ']'
}
$('axis').onclick = () => { stacked = !stacked; layout() }
$('gap').onclick = () => { wide = !wide; layout() }
$('theme').onclick = () => theme(root.dataset.theme !== 'dark')
$('all').onclick = () => expand($('extra').hidden)
$('menu').onclick = () => menu($('menu').getAttribute('aria-expanded') !== 'true')
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && $('menu').getAttribute('aria-expanded') === 'true') {menu(false);$('menu').focus()}
})
$('lang').onclick = () => {
  english = !english
  root.lang = english ? 'en' : 'zh-CN'
  document.title = local("OpenLepus · 设计系统", "OpenLepus · Design System")
  for(const el of all('[data-en]')) {
    el.dataset.zh ??= el.textContent
    el.textContent = local(el.dataset.zh, el.dataset.en)
  }
  $('menu').setAttribute('aria-label',local('菜单','Menu'))
  $('lang').lastElementChild.textContent = local('English','中文')
  theme(root.dataset.theme === 'dark')
  expand(!$('extra').hidden)
  layout()
}
for(const el of all('[data-type]')) {
  const font = style(el.firstElementChild)
  el.lastElementChild.textContent = font.fontSize + ' / ' + font.fontWeight
}
for(const el of all('[data-space]'))el.lastElementChild.textContent = style(el.children[1]).width
for(const el of all('#space i + span')) el.textContent = style(el.previousElementSibling).borderRadius
const choices = all('#choices button')
choices.forEach((el,i) => el.onclick = () => {
  choices.forEach((button,j) => {
    button.classList.toggle(active, i===j)
    button.setAttribute('aria-pressed',String(i===j))
    $('choices').nextElementSibling.children[j+1].hidden = i!==j
  })
})
const links = all('nav a')
function mark(link){
  for(const a of links) {
    a.classList.toggle(active,link===a)
    if(link===a)a.setAttribute('aria-current','location')
    else a.removeAttribute('aria-current')
  }
}
for(const a of links) a.onclick=()=>{menu(false);mark(a)}
window.addEventListener('scroll',()=>{
  const candidates = links.filter(a=>$(a.hash.slice(1)).getBoundingClientRect().top<=110)
  const target = links.find(a=>a.hash===location.hash)
  const targetTop=target ? $(target.hash.slice(1)).getBoundingClientRect().top : -1
  const match=targetTop>=0 && targetTop<innerHeight ? target : null
  mark(match || candidates.at(-1) || links[0])
},{passive:true})
choices[0].click()
mark(links[0])
layout()
theme(matchMedia('(prefers-color-scheme: dark)').matches)
