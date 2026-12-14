param(
    [int]$Port = 8787,
    [switch]$OpenBrowser,
    [switch]$NoAutoScan
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$SrcDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir    = Split-Path -Parent $SrcDir
$DataDir    = Join-Path $RootDir 'data'
$PublicDir  = Join-Path $RootDir 'public'
$ScannerPs1 = Join-Path $SrcDir 'scanner.ps1'

. $ScannerPs1

New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

$script:ScanPS = $null
$script:ScanHandle = $null
$script:ScanStatus = [PSCustomObject]@{
    running    = $false
    startedAt  = $null
    finishedAt = $null
    lastError  = ''
    lastResult = $null
}
$script:NextAutoScanAt = (Get-Date).AddMinutes(1)

function Start-BackgroundScan {
    param([string]$OnlyItemId = '')
    if ($script:ScanPS -and -not $script:ScanHandle.IsCompleted) {
        return $false
    }
    $script:ScanStatus.running = $true
    $script:ScanStatus.startedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $script:ScanStatus.lastError = ''

    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($ScannerPath, $DataPath, $ItemId)
        . $ScannerPath
        return (Run-FullScan -DataDir $DataPath -OnlyItemId $ItemId)
    }).AddArgument($ScannerPs1).AddArgument($DataDir).AddArgument($OnlyItemId)

    $script:ScanPS = $ps
    $script:ScanHandle = $ps.BeginInvoke()
    return $true
}

function Poll-BackgroundScan {
    if ($script:ScanPS -and $script:ScanHandle.IsCompleted) {
        try {
            $res = $script:ScanPS.EndInvoke($script:ScanHandle)
            $script:ScanStatus.lastResult = if ($res -and $res.Count -gt 0) { $res[0] } else { $null }
            if ($script:ScanPS.Streams.Error.Count -gt 0) {
                $script:ScanStatus.lastError = ($script:ScanPS.Streams.Error | ForEach-Object { $_.ToString() }) -join '; '
            }
        } catch {
            $script:ScanStatus.lastError = $_.Exception.Message
        } finally {
            $script:ScanPS.Dispose()
            $script:ScanPS = $null
            $script:ScanHandle = $null
            $script:ScanStatus.running = $false
            $script:ScanStatus.finishedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            $cfg = Read-JsonFileSafe -Path (Join-Path $DataDir 'config.json') -Default ([PSCustomObject]@{ autoScanMinutes = 15 })
            $mins = if ($cfg.autoScanMinutes -and [int]$cfg.autoScanMinutes -ge 3) { [int]$cfg.autoScanMinutes } else { 15 }
            $script:NextAutoScanAt = (Get-Date).AddMinutes($mins)
        }
    }
}

function Read-HttpRequest {
    param([System.Net.Sockets.NetworkStream]$Stream)
    $Stream.ReadTimeout = 500
    $ms = New-Object System.IO.MemoryStream
    $buf = New-Object byte[] 4096
    $headerEnd = -1
    $contentLength = 0

    try {
        while ($true) {
            $n = $Stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $arr = $ms.ToArray()
            if ($headerEnd -lt 0) {
                for ($i = 0; $i -le $arr.Length - 4; $i++) {
                    if ($arr[$i] -eq 13 -and $arr[$i+1] -eq 10 -and $arr[$i+2] -eq 13 -and $arr[$i+3] -eq 10) {
                        $headerEnd = $i + 4
                        $hdrText = [System.Text.Encoding]::ASCII.GetString($arr, 0, $i)
                        if ($hdrText -match '(?im)^Content-Length:\s*(\d+)') {
                            $contentLength = [int]$Matches[1]
                        }
                        break
                    }
                }
            }
            if ($headerEnd -ge 0 -and ($arr.Length - $headerEnd) -ge $contentLength) {
                break
            }
        }
    } catch {
        return $null
    }

    $allBytes = $ms.ToArray()
    if ($headerEnd -lt 0) { return $null }

    $headerStr = [System.Text.Encoding]::ASCII.GetString($allBytes, 0, $headerEnd - 4)
    $lines = $headerStr -split "`r`n"
    if ($lines.Count -eq 0) { return $null }
    $parts = $lines[0].Split(' ')
    if ($parts.Count -lt 2) { return $null }

    $rawTarget = $parts[1]
    $qIdx = $rawTarget.IndexOf('?')
    $pathOnly = if ($qIdx -ge 0) { $rawTarget.Substring(0, $qIdx) } else { $rawTarget }

    $body = ''
    if ($contentLength -gt 0 -and $allBytes.Length -ge ($headerEnd + $contentLength)) {
        $body = [System.Text.Encoding]::UTF8.GetString($allBytes, $headerEnd, $contentLength)
    }

    return [PSCustomObject]@{
        Method = $parts[0].ToUpperInvariant()
        Path   = $pathOnly.ToLowerInvariant()
        Body   = $body
    }
}

function Write-HttpResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$StatusCode,
        [string]$StatusText,
        [string]$ContentType,
        [byte[]]$BodyBytes
    )
    $hdr = "HTTP/1.1 $StatusCode $StatusText`r`n" +
           "Content-Type: $ContentType`r`n" +
           "Content-Length: $($BodyBytes.Length)`r`n" +
           "Access-Control-Allow-Origin: *`r`n" +
           "Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS`r`n" +
           "Access-Control-Allow-Headers: Content-Type`r`n" +
           "Connection: close`r`n`r`n"
    $hdrBytes = [System.Text.Encoding]::ASCII.GetBytes($hdr)
    $Stream.Write($hdrBytes, 0, $hdrBytes.Length)
    if ($BodyBytes.Length -gt 0) {
        $Stream.Write($BodyBytes, 0, $BodyBytes.Length)
    }
    $Stream.Flush()
}

function Send-HttpJson {
    param($Stream, $Data, [int]$StatusCode = 200)
    $stText = switch ($StatusCode) { 200 {'OK'} 400 {'Bad Request'} 404 {'Not Found'} default {'Internal Server Error'} }
    $json = $Data | ConvertTo-Json -Depth 10
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Write-HttpResponse -Stream $Stream -StatusCode $StatusCode -StatusText $stText -ContentType 'application/json; charset=utf-8' -BodyBytes $bytes
}

function Send-HttpHtml {
    param($Stream, [string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) {
        Write-HttpResponse -Stream $Stream -StatusCode 404 -StatusText 'Not Found' -ContentType 'text/plain; charset=utf-8' -BodyBytes ([System.Text.Encoding]::UTF8.GetBytes('Not Found'))
        return
    }
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    Write-HttpResponse -Stream $Stream -StatusCode 200 -StatusText 'OK' -ContentType 'text/html; charset=utf-8' -BodyBytes $bytes
}

# Avoid crashing if another instance is already listening on the same port
$alreadyRunning = $false
try {
    $hc = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/api/health" -TimeoutSec 2 -ErrorAction Stop
    if ($hc -and $hc.ok) { $alreadyRunning = $true }
} catch {}

if ($alreadyRunning) {
    Write-Output ("PC Price Hunter đã chạy sẵn tại http://127.0.0.1:$Port/")
    if ($OpenBrowser) {
        Start-Process "http://127.0.0.1:$Port/"
    }
    exit 0
}

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()

Write-Output ("PC Price Hunter đang chạy tại http://127.0.0.1:$Port/")
if ($OpenBrowser) {
    Start-Process "http://127.0.0.1:$Port/"
}

try {
    while ($true) {
        Poll-BackgroundScan

        if (-not $NoAutoScan -and -not $script:ScanStatus.running -and (Get-Date) -ge $script:NextAutoScanAt) {
            [void](Start-BackgroundScan)
        }

        if (-not $listener.Pending()) {
            Start-Sleep -Milliseconds 60
            continue
        }

        $client = $null
        try {
            $client = $listener.AcceptTcpClient()
            $stream = $client.GetStream()
            $req = Read-HttpRequest -Stream $stream
            if ($null -eq $req) { continue }
            $method = $req.Method
            $path = $req.Path

            try {
                if ($method -eq 'OPTIONS') {
                    Send-HttpJson -Stream $stream -Data @{ ok = $true } -StatusCode 200
                    continue
                }

                if ($method -eq 'GET' -and $path -eq '/favicon.ico') {
                    Write-HttpResponse -Stream $stream -StatusCode 204 -StatusText 'No Content' -ContentType 'image/x-icon' -BodyBytes ([byte[]]@())
                    continue
                }

                if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
                    Send-HttpHtml -Stream $stream -FilePath (Join-Path $PublicDir 'index.html')
                    continue
                }

                if ($method -eq 'GET' -and $path -eq '/api/health') {
                    Send-HttpJson -Stream $stream -Data @{
                        ok             = $true
                        port           = $Port
                        scanStatus     = $script:ScanStatus
                        nextAutoScanAt = $script:NextAutoScanAt.ToString('yyyy-MM-dd HH:mm:ss')
                    }
                    continue
                }

                if ($method -eq 'GET' -and $path -eq '/api/state') {
                    $wl   = Read-JsonFileSafe -Path (Join-Path $DataDir 'watchlist.json') -Default ([PSCustomObject]@{ items = @() })
                    $res  = Read-JsonFileSafe -Path (Join-Path $DataDir 'results.json') -Default ([PSCustomObject]@{ lastScanAt = $null; items = @{} })
                    $hist = Read-JsonFileSafe -Path (Join-Path $DataDir 'history.json') -Default ([PSCustomObject]@{})
                    $cfg  = Read-JsonFileSafe -Path (Join-Path $DataDir 'config.json') -Default ([PSCustomObject]@{
                        telegramBotToken = ''
                        telegramChatId   = ''
                        telegramEnabled  = $false
                        autoScanMinutes  = 15
                        minDropPercent   = 5
                        chototRegion     = ''
                    })
                    $ing  = @(Read-JsonFileSafe -Path (Join-Path $DataDir 'ingested.json') -Default @())
                    Send-HttpJson -Stream $stream -Data @{
                        watchlist      = $wl
                        results        = $res
                        history        = $hist
                        config         = $cfg
                        ingestedCount  = $ing.Count
                        scanStatus     = $script:ScanStatus
                        nextAutoScanAt = $script:NextAutoScanAt.ToString('yyyy-MM-dd HH:mm:ss')
                    }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/watchlist') {
                    $obj = $req.Body | ConvertFrom-Json
                    if (-not $obj -or $null -eq (Get-Prop $obj 'items' $null)) {
                        Send-HttpJson -Stream $stream -Data @{ ok = $false; error = 'Thiếu danh sách items' } -StatusCode 400
                        continue
                    }
                    Write-JsonFileUtf8 -Path (Join-Path $DataDir 'watchlist.json') -Data ([PSCustomObject]@{ items = @($obj.items) })
                    Send-HttpJson -Stream $stream -Data @{ ok = $true; count = @($obj.items).Count }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/config') {
                    $obj = $req.Body | ConvertFrom-Json
                    Write-JsonFileUtf8 -Path (Join-Path $DataDir 'config.json') -Data $obj
                    $mins = if ((Get-Prop $obj 'autoScanMinutes' 15) -ge 3) { [int](Get-Prop $obj 'autoScanMinutes' 15) } else { 15 }
                    $script:NextAutoScanAt = (Get-Date).AddMinutes($mins)
                    Send-HttpJson -Stream $stream -Data @{ ok = $true }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/scan') {
                    $itemId = ''
                    if (-not [string]::IsNullOrWhiteSpace($req.Body)) {
                        try { $p = $req.Body | ConvertFrom-Json; $itemId = [string](Get-Prop $p 'itemId' '') } catch {}
                    }
                    $started = Start-BackgroundScan -OnlyItemId $itemId
                    Send-HttpJson -Stream $stream -Data @{ ok = $true; started = $started; scanStatus = $script:ScanStatus }
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/telegram/test') {
                    $p = if (-not [string]::IsNullOrWhiteSpace($req.Body)) { $req.Body | ConvertFrom-Json } else { $null }
                    $cfg = Read-JsonFileSafe -Path (Join-Path $DataDir 'config.json') -Default ([PSCustomObject]@{})
                    $tok = [string](Get-Prop $p 'telegramBotToken' (Get-Prop $cfg 'telegramBotToken' ''))
                    $cid = [string](Get-Prop $p 'telegramChatId' (Get-Prop $cfg 'telegramChatId' ''))
                    $msg = "✅ <b>PC Price Hunter</b> kết nối Telegram thành công lúc $(Get-Date -Format 'HH:mm:ss dd/MM/yyyy')!"
                    $r = Send-TelegramMessage -BotToken $tok -ChatId $cid -HtmlText $msg
                    Send-HttpJson -Stream $stream -Data $r -StatusCode $(if ($r.Ok) { 200 } else { 400 })
                    continue
                }

                if ($method -eq 'POST' -and $path -eq '/api/ingest') {
                    $payload = $req.Body | ConvertFrom-Json
                    $incoming = @()
                    if ($payload -is [System.Array]) { $incoming = $payload }
                    elseif ($null -ne (Get-Prop $payload 'items' $null)) { $incoming = @(Get-Prop $payload 'items' @()) }

                    $ingPath = Join-Path $DataDir 'ingested.json'
                    $existing = @(Read-JsonFileSafe -Path $ingPath -Default @())
                    $byUrl = @{}
                    foreach ($e in $existing) { if ($e.Url) { $byUrl[[string]$e.Url] = $e } }

                    $nowIso = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    $added = 0
                    foreach ($it in $incoming) {
                        $title = ([string](Get-Prop $it 'Title' '')).Trim()
                        $url   = ([string](Get-Prop $it 'Url' '')).Trim()
                        $price = [long]0
                        $pRaw = Get-Prop $it 'Price' $null
                        if ($null -ne $pRaw) { [void][long]::TryParse(([string]$pRaw -replace '[^\d]',''), [ref]$price) }
                        if ([string]::IsNullOrWhiteSpace($title) -or [string]::IsNullOrWhiteSpace($url) -or $price -le 0) { continue }
                        $src  = [string](Get-Prop $it 'Source' 'Bookmarklet')
                        $cond = [string](Get-Prop $it 'Condition' $(if ($src -match 'Facebook|FB|Marketplace|Chợ') { '2nd' } else { 'new' }))
                        $loc  = [string](Get-Prop $it 'Location' '')
                        $byUrl[$url] = [PSCustomObject]@{
                            Id        = ("ing:" + [Math]::Abs($url.GetHashCode()))
                            Source    = $src
                            Condition = $cond
                            Title     = $title
                            Price     = $price
                            Url       = $url
                            InStock   = $true
                            Location  = $loc
                            PostedAt  = $nowIso
                        }
                        $added++
                    }

                    $merged = @($byUrl.Values | Select-Object -Last 500)
                    Write-JsonFileUtf8 -Path $ingPath -Data $merged

                    $wl = Read-JsonFileSafe -Path (Join-Path $DataDir 'watchlist.json') -Default ([PSCustomObject]@{ items = @() })
                    $resObj = Read-JsonFileSafe -Path (Join-Path $DataDir 'results.json') -Default ([PSCustomObject]@{ lastScanAt = $nowIso; items = @{} })
                    $cfg = Read-JsonFileSafe -Path (Join-Path $DataDir 'config.json') -Default ([PSCustomObject]@{ telegramEnabled = $false; minDropPercent = 5 })
                    $notifiedMap = Convert-PsObjToHashtable (Read-JsonFileSafe -Path (Join-Path $DataDir 'notified.json') -Default ([PSCustomObject]@{}))
                    $resItems = Convert-PsObjToHashtable (Get-Prop $resObj 'items' $null)

                    $matchedCount = 0
                    $alertsSent = 0
                    foreach ($w in @($wl.items)) {
                        if (-not $w.enabled) { continue }
                        $existingListings = if ($resItems.ContainsKey($w.id)) { Get-Prop $resItems[$w.id] 'listings' $null } else { $null }
                        $curListings = ConvertTo-ArrayList $existingListings
                        $seen = @{}
                        foreach ($c in $curListings) { if ($c.Url) { $seen[[string]$c.Url] = $true } }
                        $newlyMatched = New-Object System.Collections.ArrayList
                        foreach ($m in $merged) {
                            if (-not $seen.ContainsKey($m.Url) -and (Test-ListingMatch -Item $w -Listing $m)) {
                                $seen[$m.Url] = $true
                                [void]$curListings.Add($m)
                                [void]$newlyMatched.Add($m)
                                $matchedCount++
                            }
                        }
                        if ($newlyMatched.Count -gt 0) {
                            $sortedListings = [object[]]@($curListings | Sort-Object @{Expression={ -not $_.InStock }}, @{Expression={ [long]$_.Price }})
                            $inStock = @($sortedListings | Where-Object { $_.InStock })
                            $minNew = ($inStock | Where-Object { $_.Condition -eq 'new' } | Select-Object -First 1)
                            $min2nd = ($inStock | Where-Object { $_.Condition -eq '2nd' } | Select-Object -First 1)
                            $best = ($inStock | Select-Object -First 1)
                            $resItems[$w.id] = [PSCustomObject]@{
                                itemId      = $w.id
                                itemName    = $w.name
                                targetPrice = [long](Get-Prop $w 'targetPrice' 0)
                                scannedAt   = $nowIso
                                bestPrice   = if ($best) { [long]$best.Price } else { $null }
                                bestNew     = if ($minNew) { [long]$minNew.Price } else { $null }
                                best2nd     = if ($min2nd) { [long]$min2nd.Price } else { $null }
                                totalFound  = $sortedListings.Count
                                listings    = $sortedListings
                                sourceStats = if ($resItems.ContainsKey($w.id)) { [object[]]@(Get-Prop $resItems[$w.id] 'sourceStats' @()) } else { @() }
                            }

                            $minDrop = [double](Get-Prop $cfg 'minDropPercent' 5.0)
                            $alerts = @(Select-DealsToAlert -Item $w -Listings ([object[]]$newlyMatched.ToArray()) -NotifiedMap $notifiedMap -MinDropPercent $minDrop)
                            foreach ($al in $alerts) {
                                $tgEn = Get-Prop $cfg 'telegramEnabled' $false
                                $tgTok = [string](Get-Prop $cfg 'telegramBotToken' '')
                                $tgCid = [string](Get-Prop $cfg 'telegramChatId' '')
                                if ($tgEn -and -not [string]::IsNullOrWhiteSpace($tgTok) -and -not [string]::IsNullOrWhiteSpace($tgCid)) {
                                    $msgHtml = Build-TelegramDealMessage -Item $w -Deal $al -Reason $al.Reason
                                    $sr = Send-TelegramMessage -BotToken $tgTok -ChatId $tgCid -HtmlText $msgHtml
                                    if ($sr.Ok) {
                                        $notifiedMap[$al.Key] = [PSCustomObject]@{ price = [long]$al.Price; at = $nowIso; title = $al.Title }
                                        $alertsSent++
                                    }
                                }
                            }
                        }
                    }
                    Write-JsonFileUtf8 -Path (Join-Path $DataDir 'results.json') -Data ([PSCustomObject]@{ lastScanAt = $nowIso; items = $resItems })
                    Write-JsonFileUtf8 -Path (Join-Path $DataDir 'notified.json') -Data $notifiedMap

                    Send-HttpJson -Stream $stream -Data @{ ok = $true; received = $added; matchedWatchlist = $matchedCount; alertsSent = $alertsSent }
                    continue
                }

                Send-HttpJson -Stream $stream -Data @{ ok = $false; error = 'Không tìm thấy API' } -StatusCode 404
            } catch {
                try { Send-HttpJson -Stream $stream -Data @{ ok = $false; error = $_.Exception.Message } -StatusCode 500 } catch {}
            }
        } catch {
            # Never let a single client socket/disconnect error crash the server loop
        } finally {
            if ($client) { try { $client.Close() } catch {} }
        }
    }
} finally {
    if ($script:ScanPS) { try { $script:ScanPS.Stop(); $script:ScanPS.Dispose() } catch {} }
    $listener.Stop()
}
