$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$TestDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $TestDir
. (Join-Path $RootDir 'src\scanner.ps1')

$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Cond, [string]$Msg)
    if ($Cond) {
        $script:Passed++
        Write-Output "PASS | $Msg"
    } else {
        $script:Failed++
        Write-Output "FAIL | $Msg"
    }
}

Write-Output '=== 1. PARSER TESTS ON REAL CAPTURED DATA ==='
$fixDir = Join-Path $TestDir 'fixtures'

$ctRaw = [System.IO.File]::ReadAllText((Join-Path $fixDir 'Chotot_UTF8.txt'), [System.Text.Encoding]::UTF8)
$ctRows = @(Parse-ChototJson $ctRaw)
Assert-True ($ctRows.Count -ge 3) ("Chợ Tốt parser returned $($ctRows.Count) rows")
Assert-True ($ctRows[0].Condition -eq '2nd' -and $ctRows[0].Price -gt 0 -and $ctRows[0].Url -like 'https://www.chotot.com/*.htm') "Chợ Tốt row fields valid"
Assert-True ($ctRows[0].Location -notmatch 'Ã|Â|Æ') ("Chợ Tốt UTF-8 clean: " + $ctRows[0].Location)

$pvRaw = [System.IO.File]::ReadAllText((Join-Path $fixDir 'PhongVu_POST.txt'), [System.Text.Encoding]::UTF8)
$pvRows = @(Parse-PhongVuJson $pvRaw)
Assert-True ($pvRows.Count -ge 3) ("Phong Vũ parser returned $($pvRows.Count) rows")
$pvAsus = $pvRows | Where-Object { $_.Title -match 'Asus Dual.*9060 XT' } | Select-Object -First 1
Assert-True ($null -ne $pvAsus -and $pvAsus.Price -eq 21890000 -and $pvAsus.InStock -eq $true) "Phong Vũ Asus Dual RX 9060 XT parsed accurately"
$pvOos = $pvRows | Where-Object { $_.Title -match 'Gigabyte.*9060 XT' } | Select-Object -First 1
Assert-True ($null -ne $pvOos -and $pvOos.InStock -eq $false) "Phong Vũ out-of-stock (totalAvailable=0) flagged correctly"

$gvRaw = [System.IO.File]::ReadAllText((Join-Path $fixDir 'GearVN_HTML.txt'), [System.Text.Encoding]::UTF8)
$gvRows = @(Parse-GearVnHtml $gvRaw)
Assert-True ($gvRows.Count -ge 2) ("GearVN parser returned $($gvRows.Count) rows")
$gvAsus = $gvRows | Where-Object { $_.Title -match 'ASUS Prime.*9060 XT' } | Select-Object -First 1
Assert-True ($null -ne $gvAsus -and $gvAsus.Price -eq 23690000) "GearVN picks sale price (23.690.000đ) instead of old price (24.190.000đ)"

$tdRaw = [System.IO.File]::ReadAllText((Join-Path $fixDir 'TanDoanh_FULL.txt'), [System.Text.Encoding]::UTF8)
$tdRows = @(Parse-TanDoanhHtml $tdRaw)
Assert-True ($tdRows.Count -ge 10) ("Tân Doanh parser returned $($tdRows.Count) rows")
$tdB550 = $tdRows | Where-Object { $_.Title -match 'ASROCK B550M Pro-A' } | Select-Object -First 1
Assert-True ($null -ne $tdB550 -and $tdB550.Price -eq 2490000 -and $tdB550.Title -notmatch '&#8211;') "Tân Doanh HTML entity decoded & price parsed (2.490.000đ)"

$kcRaw = [System.IO.File]::ReadAllText((Join-Path $fixDir 'KCCShop.txt'), [System.Text.Encoding]::UTF8)
$kcRows = @(Parse-KccShopHtml $kcRaw)
Assert-True ($kcRows.Count -ge 5) ("KCCShop parser returned $($kcRows.Count) rows")
Assert-True ($kcRows[0].Price -gt 0 -and $kcRows[0].Url -like 'https://kccshop.vn/*') "KCCShop fields valid"

# VOZ F68 parser tests on real captured RSS & HTML
$vozHtml = [System.IO.File]::ReadAllText((Join-Path $fixDir 'voz_f68_html.txt'), [System.Text.Encoding]::UTF8)
$vozRss  = [System.IO.File]::ReadAllText((Join-Path $fixDir 'voz_f68_rss.txt'), [System.Text.Encoding]::UTF8)
$vozPref = Parse-VozPrefixMap $vozHtml
Assert-True ($vozPref.Count -ge 10 -and $vozPref['1307171'] -eq 'HN' -and $vozPref['1298435'] -eq 'SG') ("VOZ prefix map extracted $($vozPref.Count) threads with SG/HN labels")
$vozRows = @(Parse-VozF68Rss -RssXml $vozRss -PrefixMap $vozPref)
Assert-True ($vozRows.Count -ge 5) ("VOZ F68 RSS parser extracted $($vozRows.Count) priced item lines")
Assert-True (@($vozRows | Where-Object { $_.Title -match 'Tìm mua combo AMD|Tìm kèo trade' }).Count -eq 0) "Control FAIL: VOZ parser skips buying & trade threads"
Assert-True (@($vozRows | Where-Object { $_.Title -match 'Đã Bán' }).Count -eq 0) "Control FAIL: VOZ parser skips sold lines"
Assert-True (@($vozRows | Where-Object { $_.Title -match 'R5 5600' -and $_.Price -eq 2300000 -and $_.Location -eq 'Hà Nội (VOZ HN)' }).Count -ge 1) "VOZ parser parses multi-item line price (2300k) and HN prefix accurately"

# VOZ price format unit & control tests
Assert-True ((Parse-VozPrice 'CPU 5700X3D giá 4tr6 bao test') -eq 4600000) "VOZ price: 4tr6 -> 4,600,000"
Assert-True ((Parse-VozPrice 'RX 9060XT 16GB 10.8tr') -eq 10800000) "VOZ price: 10.8tr -> 10,800,000"
Assert-True ((Parse-VozPrice 'Main B550M Pro4 1m4') -eq 1400000) "VOZ price: 1m4 -> 1,400,000 (does not confuse B550M)"
Assert-True ((Parse-VozPrice 'SSD 1TB NVMe 1450k') -eq 1450000) "VOZ price: 1450k -> 1,450,000"
Assert-True ((Parse-VozPrice 'Main B550M + 5700X3D bus 3k2 BH 08/2028 LH 0946789015') -eq 0) "Control FAIL: VOZ price ignores B550M, 3k2, date and phone number"

Write-Output "`n=== 2. BAD INPUT & EDGE CASE TESTS ==="
Assert-True (@(Parse-ChototJson '').Count -eq 0) "Empty Chợ Tốt returns 0"
Assert-True (@(Parse-ChototJson '{broken json').Count -eq 0) "Malformed Chợ Tốt JSON returns 0 without throwing"
Assert-True (@(Parse-PhongVuJson '{}').Count -eq 0) "Empty Phong Vũ JSON returns 0"
Assert-True (@(Parse-GearVnHtml '<html>Liên hệ</html>').Count -eq 0) "GearVN no-price HTML returns 0"
Assert-True (@(Parse-TanDoanhHtml '<div>no products</div>').Count -eq 0) "Tân Doanh empty HTML returns 0"
Assert-True (@(Parse-KccShopHtml '<div>empty</div>').Count -eq 0) "KCCShop empty HTML returns 0"
Assert-True ((Parse-VndNumber 'Liên hệ') -eq 0) "Parse-VndNumber returns 0 for non-numeric text"
Assert-True ((Parse-VndNumber '12.490.000 ₫') -eq 12490000) "Parse-VndNumber parses dotted VND"

Write-Output "`n=== 3. WATCHLIST FILTER & CONTROL CASES ==="
$wl = (Get-Content -LiteralPath (Join-Path $RootDir 'data\watchlist.json') -Raw -Encoding UTF8) | ConvertFrom-Json
$vgaItem = $wl.items | Where-Object { $_.id -eq 'vga-9060xt-16gb-2fan' } | Select-Object -First 1
$cpuItem = $wl.items | Where-Object { $_.id -eq 'cpu-5700x3d-5600x3d' } | Select-Object -First 1

$goodVga = [PSCustomObject]@{ Title = 'Card màn hình Asus Dual Radeon RX 9060 XT 16GB GDDR6'; Price = 12200000; InStock = $true }
$badVga8g = [PSCustomObject]@{ Title = 'Card màn hình Asus Dual Radeon RX 9060 XT 8GB GDDR6'; Price = 9500000; InStock = $true }
$badVgaPc = [PSCustomObject]@{ Title = 'PC Gaming R5 5600X / VGA RX 9060 XT 16GB'; Price = 17500000; InStock = $true }
$badVgaFakePrice = [PSCustomObject]@{ Title = 'Sapphire Pulse RX 9060 XT 16GB'; Price = 100000; InStock = $true }
$goodCpu = [PSCustomObject]@{ Title = 'CPU AMD Ryzen 7 5700X3D Tray New BH 36T'; Price = 4950000; InStock = $true }
$badCpuCombo = [PSCustomObject]@{ Title = 'Combo Main B550 + CPU 5700X3D'; Price = 7200000; InStock = $true }

Assert-True (Test-ListingMatch -Item $vgaItem -Listing $goodVga) "Matches valid 9060 XT 16GB 2-fan"
Assert-True (-not (Test-ListingMatch -Item $vgaItem -Listing $badVga8g)) "Control FAIL: rejects 8GB variant"
Assert-True (-not (Test-ListingMatch -Item $vgaItem -Listing $badVgaPc)) "Control FAIL: rejects full PC Gaming bundle"
Assert-True (-not (Test-ListingMatch -Item $vgaItem -Listing $badVgaFakePrice)) "Control FAIL: rejects fake low price below minPrice"
Assert-True (Test-ListingMatch -Item $cpuItem -Listing $goodCpu) "Matches valid 5700X3D tray"
Assert-True (-not (Test-ListingMatch -Item $cpuItem -Listing $badCpuCombo)) "Control FAIL: rejects combo listing"

Write-Output "`n=== 4. TELEGRAM ALERT & CONDITION FILTER TESTS ==="
$ssdItem = $wl.items | Where-Object { $_.id -eq 'ssd-1tb-nvme' } | Select-Object -First 1
$notified = @{
    'cpu-5700x3d-5600x3d|chotot:111' = [PSCustomObject]@{ price = 4800000; at = '2026-12-13' }
    'cpu-5700x3d-5600x3d|chotot:222' = [PSCustomObject]@{ price = 4800000; at = '2026-12-13' }
    'cpu-5700x3d-5600x3d|chotot:333' = [PSCustomObject]@{ price = 4800000; at = '2026-12-13' }
}
$candidates = @(
    [PSCustomObject]@{ Id='chotot:111'; Source='Chợ Tốt'; Condition='2nd'; Title='5700X3D cũ'; Price=4800000; Url='u1'; InStock=$true; Location='Q1' },  # same price -> skip
    [PSCustomObject]@{ Id='chotot:222'; Source='Chợ Tốt'; Condition='2nd'; Title='5700X3D cũ'; Price=4650000; Url='u2'; InStock=$true; Location='Q1' },  # -3.1% < 5% -> skip
    [PSCustomObject]@{ Id='chotot:333'; Source='Chợ Tốt'; Condition='2nd'; Title='5700X3D cũ'; Price=4400000; Url='u3'; InStock=$true; Location='Q1' },  # -8.3% >= 5% -> alert!
    [PSCustomObject]@{ Id='fb:444'; Source='FB Marketplace'; Condition='2nd'; Title='5700X3D <script>&test'; Price=4700000; Url='u4'; InStock=$true; Location='HCM' }, # new 2nd <= 4.8M -> alert!
    [PSCustomObject]@{ Id='fb:445'; Source='FB Marketplace'; Condition='2nd'; Title='5700X3D quá đắt'; Price=5200000; Url='u4b'; InStock=$true; Location='HCM' }, # 2nd > 4.8M -> skip!
    [PSCustomObject]@{ Id='pv:555'; Source='Phong Vũ'; Condition='new'; Title='5700X3D mới'; Price=4500000; Url='u5'; InStock=$true; Location='VN' } # new != alertCondition(2nd) -> skip
)
$alerts = @(Select-DealsToAlert -Item $cpuItem -Listings $candidates -NotifiedMap $notified -MinDropPercent 5.0)
Assert-True ($alerts.Count -eq 2) ("Alert filter selected exactly 2 alerts for 5700X3D 2nd <=4.8M (got $($alerts.Count))")
Assert-True (@($alerts | Where-Object { $_.Id -eq 'chotot:333' }).Count -eq 1) "Alerts on >=5% price drop"
Assert-True (@($alerts | Where-Object { $_.Id -eq 'fb:444' }).Count -eq 1) "Alerts on new FB Marketplace 2nd <= 4.8M"

# Verify alertCondition='new' on SSD 1TB (<=1.5M) rejects 2nd even if cheaper
$ssdCands = @(
    [PSCustomObject]@{ Id='ct:1'; Source='Chợ Tốt'; Condition='2nd'; Title='SSD 1TB NVMe cũ'; Price=1200000; Url='s1'; InStock=$true; Location='HCM' },
    [PSCustomObject]@{ Id='gv:2'; Source='GearVN'; Condition='new'; Title='SSD 1TB NVMe mới'; Price=1490000; Url='s2'; InStock=$true; Location='HCM' },
    [PSCustomObject]@{ Id='gv:3'; Source='GearVN'; Condition='new'; Title='SSD 1TB NVMe mới đắt'; Price=1550000; Url='s3'; InStock=$true; Location='HCM' }
)
$ssdAlerts = @(Select-DealsToAlert -Item $ssdItem -Listings $ssdCands -NotifiedMap @{} -MinDropPercent 5.0)
Assert-True ($ssdAlerts.Count -eq 1 -and $ssdAlerts[0].Id -eq 'gv:2') "SSD 1TB alertCondition='new' <=1.5M triggers only for new 1.49M, ignores 2nd & >1.5M"

$msgHtml = Build-TelegramDealMessage -Item $cpuItem -Deal ($alerts | Where-Object { $_.Id -eq 'fb:444' } | Select-Object -First 1) -Reason 'Test'
Assert-True ($msgHtml -notmatch '<script>' -and $msgHtml -match '&lt;script&gt;&amp;test') "Telegram HTML escapes special characters safely"
$dry = Send-TelegramMessage -BotToken 'dummy' -ChatId '123' -HtmlText $msgHtml -DryRun
Assert-True ($dry.Ok -and $dry.DryRun) "Telegram DryRun payload succeeds"

Write-Output "`n=== 5. REGRESSION TESTS (PS 5.1 ARRAY, ACCENT FILTER, CHOTOT CONDITION) ==="
$noAccentItem = [PSCustomObject]@{ id='test-ssd'; includeKeywords=@('ssd','1tb'); anyKeywords=@('nvme'); excludeKeywords=@('vỏ','bộ pc'); minPrice=500000; maxPrice=4000000 }
Assert-True (-not (Test-ListingMatch -Item $noAccentItem -Listing ([PSCustomObject]@{ Title='Thanh ly bo pc kem ssd 1tb nvme'; Price=2000000 }))) "Control FAIL: accent-insensitive filter rejects 'bo pc' against 'bộ pc'"
Assert-True (-not (Test-ListingMatch -Item $noAccentItem -Listing ([PSCustomObject]@{ Title='Vo box ssd 1tb nvme'; Price=600000 }))) "Control FAIL: accent-insensitive filter rejects 'vo' against 'vỏ'"
Assert-True (Test-ListingMatch -Item $noAccentItem -Listing ([PSCustomObject]@{ Title='SSD Kingston NV3 1TB NVMe Gen4'; Price=1500000 })) "Matches clean SSD title with accent-insensitive filter"

$ctNewJson = '{"ads":[{"list_id":12345,"subject":"SSD 1TB NVMe New Seal","price":1500000,"elt_condition":"1","region_name":"TP.HCM"}]}'
$ctNewRows = @(Parse-ChototJson $ctNewJson)
Assert-True ($ctNewRows.Count -eq 1 -and $ctNewRows[0].Condition -eq 'new') "Chotot elt_condition=1 parsed as Condition='new'"

# Repro exact op_Addition bug: history.json contains a single PSCustomObject (not array)
$singleHistObj = [PSCustomObject]@{ at='2026-12-13 16:37:17'; minPrice=1990000; source='GearVN' }
$hArr = ConvertTo-ArrayList $singleHistObj
[void]$hArr.Add([PSCustomObject]@{ at='2026-12-14 11:30:00'; minPrice=1890000; source='Phong Vũ' })
Assert-True ($hArr.Count -eq 2) "ConvertTo-ArrayList appends cleanly to single-object history without op_Addition error"
$hJson = @{ 'ssd-1tb-nvme' = [object[]]$hArr.ToArray() } | ConvertTo-Json -Depth 6
$hBack = $hJson | ConvertFrom-Json
Assert-True ($hBack.'ssd-1tb-nvme'.Count -eq 2) "Serialized history JSON preserves 2-element array cleanly"

Write-Output "`n=== 6. E2E LOCAL WEB SERVER, PORT GUARD & BOOKMARKLET INGEST TEST ==="
$testPort = 18787
$dataBackup = @{}
foreach ($f in @('ingested.json','results.json','history.json','notified.json')) {
    $p = Join-Path $RootDir ("data\$f")
    if (Test-Path -LiteralPath $p) {
        $dataBackup[$p] = [System.IO.File]::ReadAllBytes($p)
        Remove-Item -LiteralPath $p -Force
    }
}
$srvProc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $RootDir 'src\server.ps1'),'-Port',$testPort,'-NoAutoScan') -PassThru -WindowStyle Hidden
try {
    $ready = $false
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Milliseconds 300
        try {
            $h = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/api/health" -TimeoutSec 2
            if ($h.ok) { $ready = $true; break }
        } catch {}
    }
    Assert-True $ready "Local HTTP server started and passed /api/health"

    # Port-already-in-use guard: starting a second server on same port should exit 0 cleanly
    $dupProc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $RootDir 'src\server.ps1'),'-Port',$testPort,'-NoAutoScan') -PassThru -WindowStyle Hidden -Wait
    Assert-True ($dupProc.ExitCode -eq 0) ("Second server instance on same port exits cleanly with code 0 (got $($dupProc.ExitCode))")

    $htmlResp = Invoke-WebRequest -Uri "http://127.0.0.1:$testPort/" -UseBasicParsing -TimeoutSec 5
    Assert-True ($htmlResp.StatusCode -eq 200 -and $htmlResp.Content -match 'PC Price Hunter') "Web UI served cleanly on /"

    # Simulate Chrome speculative preconnect (empty TCP socket that disconnects/times out)
    $pre1 = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $testPort)
    $pre1.Close()
    $pre2 = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $testPort)
    Start-Sleep -Milliseconds 100
    $pre2.Close()
    $favResp = Invoke-WebRequest -Uri "http://127.0.0.1:$testPort/favicon.ico" -UseBasicParsing -TimeoutSec 5
    Assert-True ($favResp.StatusCode -eq 204) "Server handles /favicon.ico (204) and survives empty Chrome preconnect sockets"

    $st = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/api/state" -TimeoutSec 5
    Assert-True ($st.watchlist.items.Count -eq 5) ("Watchlist loaded 5 preconfigured target items (got $($st.watchlist.items.Count))")

    # Simulate FB Marketplace + Shopee bookmarklet ingest (1st batch -> 1 listing per item)
    $ingBody = @{
        items = @(
            @{ Source='FB Marketplace'; Condition='2nd'; Title='Bán gấp CPU Ryzen 7 5700X3D còn BH 2027'; Price=4600000; Url='https://www.facebook.com/marketplace/item/999000111/'; Location='Quận 7, TP.HCM' },
            @{ Source='Shopee'; Condition='new'; Title='Mainboard MSI B550M PRO-VDH WIFI Chính hãng'; Price=2190000; Url='https://shopee.vn/msi-b550m-i.111.222'; Location='TP.HCM' },
            @{ Source='FB Marketplace'; Condition='2nd'; Title='Bán vỏ hộp rỗng 5700X3D'; Price=50000; Url='https://www.facebook.com/marketplace/item/999000222/'; Location='Q1' }
        )
    } | ConvertTo-Json -Depth 4
    $ingBytes = [System.Text.Encoding]::UTF8.GetBytes($ingBody)
    $ingRes = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/api/ingest" -Method Post -Body $ingBytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 5
    Assert-True ($ingRes.ok -and $ingRes.received -eq 3 -and $ingRes.matchedWatchlist -eq 2) ("Bookmarklet /api/ingest received 3 and matched 2 valid items, rejected fake box (got rec=$($ingRes.received), matched=$($ingRes.matchedWatchlist))")

    # 2nd ingest onto item that already has exactly 1 listing (regression for op_Addition in /api/ingest)
    $ingBody2 = @{
        items = @(
            @{ Source='FB Marketplace'; Condition='2nd'; Title='CPU Ryzen 7 5700X3D tray đẹp'; Price=4500000; Url='https://www.facebook.com/marketplace/item/999000333/'; Location='Quận 10, TP.HCM' }
        )
    } | ConvertTo-Json -Depth 4
    $ingBytes2 = [System.Text.Encoding]::UTF8.GetBytes($ingBody2)
    $ingRes2 = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/api/ingest" -Method Post -Body $ingBytes2 -ContentType 'application/json; charset=utf-8' -TimeoutSec 5
    Assert-True ($ingRes2.ok -and $ingRes2.matchedWatchlist -eq 1) "Second /api/ingest onto 1-listing item succeeds without op_Addition error"
} finally {
    if ($srvProc -and -not $srvProc.HasExited) { Stop-Process -Id $srvProc.Id -Force -ErrorAction SilentlyContinue }
    foreach ($f in @('ingested.json','results.json','history.json','notified.json')) {
        $p = Join-Path $RootDir ("data\$f")
        if ($dataBackup.ContainsKey($p)) {
            [System.IO.File]::WriteAllBytes($p, $dataBackup[$p])
        } elseif (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Force
        }
    }
}

Write-Output "`n========================================="
Write-Output ("TOTAL PASSED: {0} | FAILED: {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
exit 0
