# Kiểm chứng hiển thị giao diện PWA ở đúng kích thước màn hình iPhone (390x844)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$OutDir = '$env:TEMP\iphone_deal_radar_ui'
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$chrome = @(
    'C:\Program Files\Google\Chrome\Application\chrome.exe',
    'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1

$workerSrc = [System.IO.File]::ReadAllText((Join-Path $Root 'worker.js'), [System.Text.Encoding]::UTF8)
$mHtml = [regex]::Match($workerSrc, '(?s)const PWA_HTML = `(<!DOCTYPE html>.*?</html>)`;')
if (-not $mHtml.Success) { Write-Error 'Không tách được PWA_HTML từ worker.js'; exit 1 }
$pwaHtml = $mHtml.Groups[1].Value -replace '\\\\B', '\B' -replace '\\\\d', '\d'

# Tiêm mock API trả dữ liệu mẫu thật để test toàn bộ UI iPhone không cần mạng
$mockApi = @'
<script>
window.fetch = async (url) => {
  if (String(url).startsWith('/api/status')) {
    return new Response(JSON.stringify({
      kvReady: true,
      watchlist: [
        { id: 'ssd-1tb-nvme', name: 'SSD 1TB NVMe', query: 'ssd 1tb nvme', targetPrice: 1500000, minPrice: 700000, maxPrice: 3500000, alertCondition: 'new', enabled: true, includeKeywords: ['ssd','1tb'], anyKeywords: ['nvme'], excludeKeywords: ['box'] },
        { id: 'vga-9060xt', name: 'VGA RX 9060 XT 16GB (2 quạt)', query: 'rx 9060 xt 16gb', targetPrice: 11000000, minPrice: 6000000, maxPrice: 18000000, alertCondition: '2nd', enabled: true, includeKeywords: ['9060','xt'], anyKeywords: ['16gb'], excludeKeywords: ['8gb'] },
        { id: 'cpu-5700x3d', name: 'CPU Ryzen 7 5700X3D', query: '5700x3d', targetPrice: 4800000, minPrice: 2500000, maxPrice: 8500000, alertCondition: '2nd', enabled: true, includeKeywords: ['5700x3d'], anyKeywords: [], excludeKeywords: ['combo'] }
      ],
      results: {
        lastScanAt: '2026-12-14 06:50:00',
        items: {
          'ssd-1tb-nvme': {
            itemId: 'ssd-1tb-nvme', itemName: 'SSD 1TB NVMe', targetPrice: 1500000, scannedAt: '2026-12-14 06:50:00',
            bestPrice: 1450000, bestNew: 1490000, best2nd: 1450000, totalFound: 3,
            listings: [
              { id: 'voz:1', source: 'VOZ F68', condition: '2nd', title: 'SSD Kingston NV2 1TB NVMe còn BH 2027 - 1tr45', price: 1450000, url: 'https://voz.vn/', inStock: true, location: 'TP.HCM (VOZ SG)', postedAt: '14/12 06:15' },
              { id: 'pv:1', source: 'Phong Vũ', condition: 'new', title: 'Ổ cứng SSD WD Blue SN580 1TB M.2 NVMe Gen4', price: 1490000, url: 'https://phongvu.vn/', inStock: true, location: 'Toàn quốc', postedAt: '' },
              { id: 'gvn:1', source: 'GearVN', condition: 'new', title: 'SSD Kingston NV3 1TB M.2 PCIe Gen4', price: 1690000, url: 'https://gearvn.com/', inStock: true, location: 'TP.HCM / HN', postedAt: '' }
            ],
            sourceStats: [
              { source: 'Chợ Tốt', ok: true, rawCount: 12 },
              { source: 'Phong Vũ', ok: true, rawCount: 18 },
              { source: 'GearVN', ok: true, rawCount: 9 },
              { source: 'Tân Doanh', ok: true, rawCount: 7 },
              { source: 'KCCShop', ok: true, rawCount: 11 },
              { source: 'VOZ F68', ok: true, rawCount: 24 }
            ]
          },
          'vga-9060xt': {
            itemId: 'vga-9060xt', itemName: 'VGA RX 9060 XT 16GB (2 quạt)', targetPrice: 11000000, scannedAt: '2026-12-14 06:50:00',
            bestPrice: 11890000, bestNew: 11890000, best2nd: null, totalFound: 1,
            listings: [
              { id: 'td:1', source: 'Tân Doanh', condition: 'new', title: 'Sapphire Pulse RX 9060 XT 16GB Dual Fan', price: 11890000, url: 'https://tandoanh.vn/', inStock: true, location: 'TP.HCM', postedAt: '' }
            ],
            sourceStats: [{ source: 'Tân Doanh', ok: true, rawCount: 4 }]
          }
        }
      },
      settings: { telegramEnabled: true, telegramChatId: '123456789', hasTelegramToken: true, telegramTokenMasked: '12345••••abcd', minDropPercent: 5, chototRegion: '13000', hasPin: true, pinFromEnv: true }
    }), { status: 200, headers: { 'Content-Type': 'application/json' } });
  }
  return new Response(JSON.stringify({ ok: true }), { status: 200 });
};
</script>
'@

$tmpDir = Join-Path $env:TEMP ('ui_test_' + [Guid]::NewGuid().ToString('N'))
$tmpProfile = Join-Path $tmpDir 'profile'
New-Item -ItemType Directory -Path $tmpProfile -Force | Out-Null

function Capture-Screen([string]$Tag, [string]$ExtraJs) {
    $file = Join-Path $tmpDir "$Tag.html"
    $png  = Join-Path $OutDir "iphone_$Tag.png"
    $doc  = $pwaHtml -replace '<head>', "<head>$mockApi"
    $doc  = $doc -replace '</body>', "<script>setTimeout(() => { $ExtraJs }, 250);</script></body>"
    [System.IO.File]::WriteAllText($file, $doc, [System.Text.UTF8Encoding]::new($false))
    $url = 'file:///' + ($file -replace '\\', '/')
    $argList = @(
        '--headless', '--disable-gpu', '--no-sandbox', '--disable-crash-reporter',
        "--user-data-dir=`"$tmpProfile`"",
        '--window-size=390,844',
        '--force-device-scale-factor=1',
        '--hide-scrollbars',
        '--virtual-time-budget=3000',
        "--screenshot=`"$png`"",
        $url
    )
    $proc = Start-Process -FilePath $chrome -ArgumentList $argList -NoNewWindow -PassThru
    if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} }
    Start-Sleep -Milliseconds 200
    if (Test-Path -LiteralPath $png) {
        Write-Output "SCREENSHOT OK: $png ($((Get-Item $png).Length) bytes)"
    } else {
        Write-Output "SCREENSHOT FAIL: $png"
    }
}

try {
    Capture-Screen 'deals_expanded' 'document.querySelector("[data-toggle]").click();'
    Capture-Screen 'watchlist' 'document.querySelector("[data-tab=watchlist]").click();'
    Capture-Screen 'settings' 'document.querySelector("[data-tab=settings]").click();'
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
