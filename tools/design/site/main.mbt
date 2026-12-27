///|
fn icon(path : String) -> String {
  "<svg class=\"" +
  @s.symbol.text() +
  "\" aria-hidden=\"true\" viewBox=\"0 0 24 24\"><path d=\"" +
  path +
  "\"/></svg>"
}

///|
fn label(zh : String, en : String) -> String {
  "<span data-en=\"" + en + "\">" + zh + "</span>"
}

///|
fn nav(key : String, path : String, zh : String, en : String) -> String {
  "<a href=\"#" +
  key +
  "\" class=\"" +
  @s.link.text() +
  "\">" +
  icon(path) +
  label(zh, en) +
  "</a>"
}

///|
fn title(zh : String, en : String) -> String {
  "<h2 class=\"" +
  @s.title.text() +
  "\">" +
  label(zh, en) +
  "<span class=\"" +
  @s.note.text() +
  "\" data-en=\"" +
  zh +
  "\">" +
  en +
  "</span></h2>"
}

///|
fn chip(name : @s.ClassName, zh : String, en : String) -> String {
  let copy = icon("M9 9h11v12H9z M15 6V3H4v12h2")
  "<button class=\"\{@s.chip.text()}\" data-copy=\"\{en}\"><span class=\"\{@s.paint.text()} \{name.text()}\"></span><span class=\"\{@s.chip_body.text()}\"><span class=\"\{@s.chip_label.text()}\">\{label(zh,en)}\{copy}</span><span class=\"\{@s.value.text()}\"></span></span></button>"
}

///|
fn sample(name : @s.ClassName, content : String) -> String {
  "<div class=\"\{@s.sample.text()}\" data-type><span class=\"\{name.text()}\">\{content}</span><span class=\"\{@s.code.text()}\"></span></div>"
}

///|
fn measure(size : @s.ClassName, index : Int32) -> String {
  "<div class=\"\{@s.measure.text()}\" data-space><span class=\"\{@s.code.text()}\">space.\{index}</span><i class=\"\{@s.ruler.text()} \{size.text()}\"></i><small class=\"\{@s.code.text()}\"></small></div>"
}

///|
fn main {
  let menu = icon("M3 6h18M3 12h18M3 18h18")
  let sun = icon(
    "M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0",
  )
  let moon = icon("M21 14A9 9 0 0 1 10 3a9.3 9.3 0 1 0 11 11Z")
  let language = icon(
    "M2 5h12M8 2v3M5 8q2 6 7 8M12 5Q10 14 3 17m10 4 4.5-11L22 21m-7-4h5",
  )
  let layers = icon("M12 3 2 8l10 5 10-5z M2 12l10 5 10-5M2 16l10 5 10-5")
  let next = icon("M5 12h14m-6-6 6 6-6 6")
  let line = @s.section_head.text()
  let buttons = @s.buttons.text()
  let sec = @s.section.text()
  let panel = @s.panel.text()
  let badge = @s.badge.text()
  let code = @s.code.text()
  let caption = @s.caption.text()
  let html =
    $|<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>OpenLepus · 设计系统</title><style>%CSS%</style>
    $|<body data-active="\{@s.current.text()}" data-open="\{@s.open_menu.text()}">
    $|<header class="\{@s.bar.text()}"><div class="\{@s.brand.text()}"><button id="menu" aria-controls="rail" aria-expanded="false" aria-label="菜单" class="\{@s.menu.text()}">\{menu}</button>%SYMBOL%OpenLepus <span class="\{@s.version.text()}">v0.1</span></div>
    $|<div class="\{@s.tools.text()}"><button id="lang" class="\{@s.tool.text()}">\{language}<span>English</span></button>
    $|<button id="theme" class="\{@s.tool.text()}" aria-label="切换主题"><span id="sun">\{sun}</span><span id="moon">\{moon}</span></button></div>
    $|</header>
    $|<div class="\{@s.grid.text()}"><nav id="rail" class="\{@s.rail.text()}">
    $|\{nav("overview","M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z","概览","Overview")}
    $|<div class="\{@s.group.text()}">\{label("设计变量","DESIGN TOKENS")}</div>
    $|\{nav("colors","M12 3a9 9 0 1 0 0 18q3 0 2-3t2-3q6 0 5-5T12 3ZM7 10h.5M11 7h.5M16 8h.5M6 14h.5","色彩","Colors")}
    $|\{nav("type","M4 20 10 4h1l6 16M6 15h9m6 5v-7q0-4-5-2m5 4q-6-1-4 3 1 3 4 0","字体排印","Typography")}
    $|\{nav("space","M3 4v16M21 4v16M6 12h12m-9-3-3 3 3 3m6-6 3 3-3 3","间距与圆角","Space &amp; radius")}
    $|<div class="\{@s.group.text()}">\{label("样式原语","PRIMITIVES")}</div>
    $|\{nav("layout","M3 4h18v16H3zM3 10h18M10 10v10","布局组合","Layout")}
    $|\{nav("states","M3 13h5l3-9 4 16 2-7h4","状态与反馈","States")}
    $|</nav>
    $|<main class="\{@s.content.text()}">
    $|<section id="overview" class="\{@s.hero.text()} \{@s.nav_heading.text()}"><div class="\{@s.art.text()}">%ART%</div>
    $|<div class="\{@s.hero_text.text()}">
    $|<div class="\{@s.eyebrow.text()}">\{layers} OPENLEPUS DESIGN SYSTEM</div>
    $|<h1 class="\{@s.heading.text()}">\{label("设计系统","Design system")}</h1>
    $|<p class="\{@s.description.text()}">\{label("用统一的色彩、排版和间距，组合出清晰易读的设备管理界面。","Compose readable device interfaces with a shared palette, type scale and spacing.")}</p></div></section>
    $|<section id="colors" class="\{sec}"><div class="\{line}">\{title("色彩","Colors")}<button id="all" class="\{@s.more.text()}" aria-expanded="false" aria-controls="extra">\{label("全部色彩","All colors")}\{next}</button></div>
    $|<div class="\{@s.vertical.text()}"><div class="\{@s.swatches.text()}">\{chip(@s.accent,"主色","Accent")}\{chip(@s.upload,"上传","Upload")}\{chip(@s.positive,"正常","Positive")}\{chip(@s.warning,"警告","Warning")}\{chip(@s.danger,"危险","Danger")}</div>
    $|<div id="extra" hidden class="\{@s.swatches.text()}">\{chip(@s.page,"页面","Page")}\{chip(@s.surface,"表面","Surface")}\{chip(@s.border,"边框","Border")}\{chip(@s.secondary,"次要文字","Secondary")}\{chip(@s.text,"主要文字","Text")}\{chip(@s.selected,"选中背景","Selected")}</div></div></section>
    $|<div class="\{@s.pair.text()}"><section id="type" class="\{sec}"><div class="\{line}">\{title("字体排印","Typography")}</div>
    $|<div class="\{panel}">\{sample(@s.metric,"128.6 Mbps")}\{sample(@s.subhead,label("网络概览","Network overview"))}\{sample(@s.body_text,label("设备已连接到本地网络","Connected to the local network"))}\{sample(@s.caption,label("上次更新于 3 秒前","Updated 3 seconds ago"))}</div></section>
    $|<section id="space" class="\{sec}"><div class="\{line}">\{title("间距与圆角","Space &amp; radius")}</div>
    $|<div class="\{panel}"><div class="\{@s.scale.text()}">\{measure(@s.space1,1)}\{measure(@s.space2,2)}\{measure(@s.space3,3)}\{measure(@s.space4,4)}\{measure(@s.space5,5)}\{measure(@s.space6,6)}</div>
    $|<div class="\{@s.radius.text()}"><i class="\{@s.box.text()}"></i><span></span><i class="\{@s.box.text()} \{@s.round_box.text()}"></i><span></span></div></div></section></div>
    $|<section id="layout" class="\{sec}"><div class="\{line}">\{title("布局组合","Layout")}<div class="\{buttons}"><button class="\{badge}" id="axis">Row</button>
    $|<button class="\{badge}" id="gap">Gap</button></div></div>
    $|<div class="\{@s.vertical.text()}"><div class="\{@s.demo.text()}"><div id="example" data-row="\{@s.horizontal.text()}" data-stack="\{@s.vertical.text()}" data-tight="\{@s.compact.text()}" data-wide="\{@s.spaced.text()}"><strong>WAN</strong><span class="\{code}">192.0.2.24</span><span class="\{@s.good.text()}">● \{label("已连接","Connected")}</span></div></div>
    $|<div class="\{@s.snippet.text()}" id="snippet"></div><p class="\{caption}">\{label("Rule 表示一条指令，Style 是一组指令。用 .. 展开 Style，单条 Rule 直接放入数组。","Rule is one instruction. Spread a Style with .. and add individual rules directly.")}</p></div></section>
    $|<section id="states" class="\{sec}"><div class="\{line}">\{title("状态与反馈","States")}</div>
    $|<div class="\{@s.vertical.text()}">
    $|<div class="\{buttons}" id="choices"><button class="\{badge}">\{label("正常","Healthy")}</button>
    $|<button class="\{badge}">\{label("警告","Warning")}</button>
    $|<button class="\{badge}">\{label("故障","Failure")}</button></div>
    $|<div class="\{@s.demo.text()}" aria-live="polite"><strong>DHCP · \{label("地址池","Address pool")}</strong><span class="\{@s.good.text()}">✓ \{label("尚有 42 个地址可分配","42 addresses available")}</span><span hidden class="\{@s.warn.text()}">△ \{label("仅余 2 个地址，请检查租约","Only 2 addresses left. Check leases.")}</span><span hidden class="\{@s.bad.text()}">× \{label("地址池已满，无法分配新地址","Pool exhausted. No addresses available.")}</span></div></div></section>
    $|<footer class="\{@s.footer.text()}"><span>OpenLepus · Spiro</span>\{label("展示数据，未连接设备","Sample data. No device connected.")}</footer></main></div>
    $|<div hidden role="status" id="toast" class="\{@s.toast.text()}"></div><script>%JS%</script></body></html>
  println(html)
}
