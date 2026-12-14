# Chạy toàn bộ bộ test JavaScript trong nhân Chromium V8 (giống Cloudflare Workers)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$FixturesDir = Join-Path (Split-Path -Parent $Root) 'pc-price-hunter\tests\fixtures'

$chrome = @(
    'C:\Program Files\Google\Chrome\Application\chrome.exe',
    'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $chrome) {
    Write-Error 'Không tìm thấy Chrome hoặc Edge để chạy kiểm thử V8.'
    exit 1
}

# Đọc worker.js và chuyển thành script thường để chạy trực tiếp qua file:/// không bị lỗi CORS
$workerSrc = [System.IO.File]::ReadAllText((Join-Path $Root 'worker.js'), [System.Text.Encoding]::UTF8)
$workerSrc = $workerSrc -replace '(?m)^export\s+default\s+', 'const worker = '
$workerSrc = $workerSrc -replace '(?m)^export\s+const\s+__test__\s*=', 'const T ='

# Nạp toàn bộ 7 file dữ liệu thật đã lưu làm fixture
$fixNames = @(
    'Chotot_UTF8.txt',
    'PhongVu_POST.txt',
    'GearVN_HTML.txt',
    'TanDoanh_FULL.txt',
    'KCCShop.txt',
    'voz_f68_html.txt',
    'voz_f68_rss.txt'
)
$fixMap = @{}
foreach ($fn in $fixNames) {
    $fp = Join-Path $FixturesDir $fn
    if (Test-Path -LiteralPath $fp) {
        $bytes = [System.IO.File]::ReadAllBytes($fp)
        $fixMap[$fn] = [Convert]::ToBase64String($bytes)
    }
}
$fixJson = $fixMap | ConvertTo-Json -Compress

# Lấy thân kiểm thử từ test_runner.html
$runnerHtml = [System.IO.File]::ReadAllText((Join-Path $Root 'tests\test_runner.html'), [System.Text.Encoding]::UTF8)
$mScript = [regex]::Match($runnerHtml, '(?is)<script type="module">(.*)</script>')
if (-not $mScript.Success) { Write-Error 'Không tìm thấy khối script trong test_runner.html'; exit 1 }
$testBody = $mScript.Groups[1].Value
$testBody = $testBody -replace '(?m)^import\s+worker.*?;\s*$', ''
$testBody = $testBody -replace 'async function loadFixture\(name\)\s*\{[\s\S]*?\}', @'
async function loadFixture(name) {
  const b64 = window.__FIXTURES__[name];
  if (!b64) throw new Error('Missing fixture ' + name);
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new TextDecoder('utf-8').decode(bytes);
}
'@

$tmpDir = Join-Path $env:TEMP ('v8test_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$tmpProfile = Join-Path $tmpDir 'profile'
New-Item -ItemType Directory -Path $tmpProfile -Force | Out-Null
$tmpHtml = Join-Path $tmpDir 'bundle.html'
$tmpOut  = Join-Path $tmpDir 'out.txt'
$tmpErr  = Join-Path $tmpDir 'err.txt'

$workerB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($workerSrc))
$testB64   = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($testBody))

$bundle = @"
<!DOCTYPE html>
<html lang="vi"><head><meta charset="utf-8"><title>V8 Test</title></head>
<body>
<pre id="report">RUNNING...</pre>
<script>
window.__FIXTURES__ = $fixJson;
function b64Utf8(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new TextDecoder('utf-8').decode(bytes);
}
try {
  const code = b64Utf8('$workerB64') + '\n;\n' + b64Utf8('$testB64');
  (0, eval)(code);
} catch (err) {
  document.getElementById('report').textContent = 'EVAL_ERROR:\n' + (err && err.stack ? err.stack : String(err));
}
</script>
</body></html>
"@
[System.IO.File]::WriteAllText($tmpHtml, $bundle, [System.Text.UTF8Encoding]::new($false))
$fileUrl = 'file:///' + ($tmpHtml -replace '\\', '/')

function Read-SharedText([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    } finally { $fs.Close() }
}

try {
    $argList = @(
        '--headless',
        '--disable-gpu',
        '--no-sandbox',
        '--disable-crash-reporter',
        "--user-data-dir=`"$tmpProfile`"",
        '--virtual-time-budget=8000',
        '--dump-dom',
        $fileUrl
    )
    $proc = Start-Process -FilePath $chrome -ArgumentList $argList -NoNewWindow -PassThru -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr
    if (-not $proc.WaitForExit(15000)) {
        try { $proc.Kill() } catch {}
    }
    Start-Sleep -Milliseconds 300
    $domText = Read-SharedText $tmpOut
    $errText = Read-SharedText $tmpErr
    $m = [regex]::Match($domText, '(?is)<pre id="report">(.*?)</pre>')
    if ($m.Success) {
        $report = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value).Trim()
        Write-Output $report
        if ($report -match '0 failed' -and $report -match 'SUMMARY:') { exit 0 } else { exit 1 }
    } else {
        Write-Output "ExitCode=$($proc.ExitCode)"
        Write-Output "STDOUT: $($domText.Substring(0, [Math]::Min(1200, $domText.Length)))"
        Write-Output "STDERR: $($errText.Substring(0, [Math]::Min(1200, $errText.Length)))"
        exit 1
    }
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
