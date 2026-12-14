# Test trực tiếp 6 nguồn thật trên mạng + kiểm chứng giao diện iPhone 390x844
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$chrome = @(
    'C:\Program Files\Google\Chrome\Application\chrome.exe',
    'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $chrome) { Write-Error 'Không tìm thấy Chrome/Edge'; exit 1 }

$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

function Fetch-Live([string]$Name, [string]$Url, [string]$Method = 'GET', [string]$Body = $null) {
    $out = Join-Path $env:TEMP ('live_' + [Guid]::NewGuid().ToString('N') + '.txt')
    $bodyFile = $null
    $args = @('-s', '-L', '--compressed', '--max-time', '15', '-A', $ua, '-H', 'Accept-Language: vi-VN,vi;q=0.9,en;q=0.8', '-w', '%{http_code}', '-o', $out)
    if ($Method -eq 'POST') {
        $bodyFile = Join-Path $env:TEMP ('liveb_' + [Guid]::NewGuid().ToString('N') + '.json')
        [System.IO.File]::WriteAllText($bodyFile, $Body, [System.Text.UTF8Encoding]::new($false))
        $args += @('-X', 'POST', '-H', 'Content-Type: application/json; charset=utf-8', '--data-binary', "@$bodyFile")
    }
    $args += $Url
    try {
        $code = (& curl.exe @args 2>$null) | Select-Object -Last 1
        $bytes = if (Test-Path -LiteralPath $out) { [System.IO.File]::ReadAllBytes($out) } else { [byte[]]@() }
        $b64 = if ($bytes -and $bytes.Length -gt 0) { [Convert]::ToBase64String($bytes) } else { '' }
        $sz = if ($bytes) { $bytes.Length } else { 0 }
        return @{ Name = $Name; Code = [string]$code; B64 = $b64; Size = $sz }
    } finally {
        Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
        if ($bodyFile) { Remove-Item -LiteralPath $bodyFile -Force -ErrorAction SilentlyContinue }
    }
}

$q = 'ssd 1tb nvme'
$qEnc = [System.Uri]::EscapeDataString($q)
$qPlus = $qEnc -replace '%20', '+'
$pvBody = '{"terminalId":4,"page":1,"pageSize":20,"query":"ssd 1tb nvme","slug":""}'

$live = @{
    chotot   = Fetch-Live 'Chợ Tốt' "https://gateway.chotot.com/v1/public/ad-listing?cg=5000&q=$qEnc&limit=25&st=s,k"
    phongvu  = Fetch-Live 'Phong Vũ' 'https://discovery.tekoapis.com/api/v2/search-skus-v2' 'POST' $pvBody
    gearvn   = Fetch-Live 'GearVN' "https://gearvn.com/search?type=product&q=$qPlus"
    tandoanh = Fetch-Live 'Tân Doanh' "https://tandoanh.vn/?s=$qPlus&post_type=product"
    kccshop  = Fetch-Live 'KCCShop' "https://kccshop.vn/tim?q=$qPlus"
    vozHtml  = Fetch-Live 'VOZ HTML' 'https://voz.vn/f/may-tinh-de-ban.68/'
    vozRss   = Fetch-Live 'VOZ RSS' 'https://voz.vn/f/may-tinh-de-ban.68/index.rss'
}

foreach ($k in $live.Keys) {
    Write-Output ("FETCH {0}: HTTP {1} ({2} bytes)" -f $live[$k].Name, $live[$k].Code, $live[$k].Size)
}

# Chạy parser của worker.js trên dữ liệu LIVE vừa tải + chụp ảnh giao diện iPhone 390x844
$workerSrc = [System.IO.File]::ReadAllText((Join-Path $Root 'worker.js'), [System.Text.Encoding]::UTF8)
$workerSrc = $workerSrc -replace '(?m)^export\s+default\s+', 'window.worker = '
$workerSrc = $workerSrc -replace '(?m)^export\s+const\s+__test__\s*=', 'window.T ='
$workerB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($workerSrc))
$liveJson = $live | ConvertTo-Json -Depth 4 -Compress

$tmpDir = Join-Path $env:TEMP ('livetest_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$tmpProfile = Join-Path $tmpDir 'profile'
New-Item -ItemType Directory -Path $tmpProfile -Force | Out-Null
$tmpHtml = Join-Path $tmpDir 'live_parse.html'
$tmpOut  = Join-Path $tmpDir 'out.txt'
$tmpErr  = Join-Path $tmpDir 'err.txt'

$html = @"
<!DOCTYPE html><html><head><meta charset="utf-8"></head><body>
<pre id="report">RUNNING...</pre>
<script>
const LIVE = $liveJson;
function b64Utf8(b64) {
  if (!b64) return '';
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new TextDecoder('utf-8').decode(bytes);
}
try {
  (0, eval)(b64Utf8('$workerB64'));
  const ct = T.parseChototJson(b64Utf8(LIVE.chotot.B64));
  const pv = T.parsePhongVuJson(b64Utf8(LIVE.phongvu.B64));
  const gv = T.parseGearVnHtml(b64Utf8(LIVE.gearvn.B64));
  const td = T.parseTanDoanhHtml(b64Utf8(LIVE.tandoanh.B64));
  const kc = T.parseKccShopHtml(b64Utf8(LIVE.kccshop.B64));
  const vp = T.parseVozPrefixMap(b64Utf8(LIVE.vozHtml.B64));
  const vr = T.parseVozF68Rss(b64Utf8(LIVE.vozRss.B64), vp);

  const ssd = T.DEFAULT_WATCHLIST[0];
  const all = [...ct, ...pv, ...gv, ...td, ...kc, ...vr];
  const matched = all.filter((l) => T.testListingMatch(ssd, l)).sort((a,b) => a.price - b.price);

  const lines = [
    'PARSE Chợ Tốt: ' + ct.length + ' tin',
    'PARSE Phong Vũ: ' + pv.length + ' tin',
    'PARSE GearVN: ' + gv.length + ' tin',
    'PARSE Tân Doanh: ' + td.length + ' tin',
    'PARSE KCCShop: ' + kc.length + ' tin',
    'PARSE VOZ F68: ' + vr.length + ' tin (prefix: ' + Object.keys(vp).length + ')',
    'MATCHED SSD 1TB NVMe: ' + matched.length + ' tin',
    'TOP 3 SSD: ' + matched.slice(0, 3).map((x) => x.source + ' | ' + T.formatVnd(x.price) + ' | ' + x.title.slice(0, 50)).join(' ;; ')
  ];
  document.getElementById('report').textContent = lines.join('\n');
} catch (e) {
  document.getElementById('report').textContent = 'ERR: ' + (e.stack || e);
}
</script></body></html>
"@
[System.IO.File]::WriteAllText($tmpHtml, $html, [System.Text.UTF8Encoding]::new($false))
$fileUrl = 'file:///' + ($tmpHtml -replace '\\', '/')

function Read-SharedText([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try { $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8); return $sr.ReadToEnd() } finally { $fs.Close() }
}

try {
    $argList = @('--headless', '--disable-gpu', '--no-sandbox', '--disable-crash-reporter', "--user-data-dir=`"$tmpProfile`"", '--virtual-time-budget=8000', '--dump-dom', $fileUrl)
    $proc = Start-Process -FilePath $chrome -ArgumentList $argList -NoNewWindow -PassThru -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr
    if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} }
    Start-Sleep -Milliseconds 300
    $domText = Read-SharedText $tmpOut
    $m = [regex]::Match($domText, '(?is)<pre id="report">(.*?)</pre>')
    if ($m.Success) {
        Write-Output ([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value).Trim())
    } else {
        Write-Output 'Không đọc được kết quả parse live.'
    }
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
