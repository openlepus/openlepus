# Create one private identity beside its offline handout. Only the explicit
# device lists select files for Linux. Never print the card, even under bash -x.
provision_device() (
  set +x
  umask 077
  local dir=$1 model=$2 device fingerprint
  mkdir "$dir"
  openssl rand -out "$dir/device-id" -hex 16
  device="OpenLepus $model $(<"$dir/device-id")"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -days 2 -subj "/CN=$device" -addext "subjectAltName=IP:127.0.0.1,IP:10.42.0.1" \
    -keyout "$dir/server.key" -out "$dir/server.crt"
  fingerprint=$(openssl x509 -in "$dir/server.crt" -noout -fingerprint -sha256)
  openssl rand -out "$dir/password" -hex 24
  { printf 'admin:'; openssl passwd -6 -in "$dir/password"; } > "$dir/users"
  if [[ $model != Wired ]]; then
    openssl rand -out "$dir/wireless" -hex 16
  fi

  cat > "$dir/setup.html" <<HTML
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
<meta name="referrer" content="no-referrer">
<title>OpenLepus · Local setup / 本地设置</title>
<style>
  body { max-width: 42rem; margin: auto; padding: 1rem; font: 1rem/1.45 system-ui, sans-serif; color: #142732 }
  h1 { margin: 0; font-size: 1.35em }
  p { margin: .4em 0 }
  section { margin: 1em 0; padding-block-start: .6em; border-block-start: 1px solid #82949e }
  code, a { font: bold 1em/1.5 monospace; color: #00595c; overflow-wrap: anywhere }
  code { display: block; user-select: all }
  @media print { body { font-size: 10pt; padding: 0 } }
</style>
<h1>OpenLepus · Local setup / <span lang="zh-CN">本地设置</span></h1>
<p>Keep this card private. <span lang="zh-CN">请妥善保管此卡，切勿公开。</span></p>
<section>
  <b>1 · Connect offline / <span lang="zh-CN">离线连接</span></b>
  <p>Plug into a LAN port. Get an address automatically (DHCP) and open this page in a browser.</p>
  <p lang="zh-CN">用网线连接 LAN 口，自动获取地址（DHCP），用浏览器打开下方网址。</p>
  <a id="lan" href="https://10.42.0.1:443/">https://10.42.0.1:443/</a>
  <p>Virtual router only · If using port forwarding, open this on the host using the assigned port.</p>
  <p lang="zh-CN">仅限虚拟路由器 · 如已设置端口转发，在宿主机打开以下网址，端口以实际分配为准。</p>
  <a id="loopback" href="https://127.0.0.1:9443/">https://127.0.0.1:9443/</a>
</section>
<section>
  <b>2 · Check the certificate / <span lang="zh-CN">核对证书</span></b>
  <p>Before signing in, view the self-signed certificate. Stop if you cannot verify the name and full SHA-256 fingerprint.</p>
  <p lang="zh-CN">登录前查看自签名证书。若无法确认设备名称和完整的 SHA-256 指纹均与下方一致，请勿继续。</p>
  <code id="device">$device</code>
  <code id="fingerprint">${fingerprint#*=}</code>
</section>
<section>
  <b>3 · Sign in / <span lang="zh-CN">登录</span></b>
  <p>Username / <span lang="zh-CN">账户</span></p>
  <code id="username">admin</code>
  <p>Initial password / <span lang="zh-CN">初始密码</span></p>
  <code id="password">$(<"$dir/password")</code>
</section>
<section>
  <b>Reconnect / <span lang="zh-CN">重新连接</span></b>
  <p>After a LAN change, reconnect at the new address and verify the certificate again. If the trial rolls back, use the previous address. Updates keep this login. After a factory reset, reuse this card at the original address.</p>
  <p lang="zh-CN">更改 LAN 地址后，请重新连接，打开新地址并再次核对证书。若试用回滚，请用更改前的地址。系统更新保留登录信息。恢复出厂设置后，请用本卡和出厂地址重新登录。</p>
</section>
</html>
HTML
)
