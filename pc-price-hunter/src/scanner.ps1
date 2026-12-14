Set-StrictMode -Version Latest

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $ScriptDir 'parsers.ps1')
. (Join-Path $ScriptDir 'telegram.ps1')

function Read-JsonFileSafe {
    param([string]$Path, $Default)
    if (-not (Test-Path -LiteralPath $Path)) { return $Default }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
        return ($raw | ConvertFrom-Json)
    } catch {
        return $Default
    }
}

function ConvertTo-ArrayList {
    param($Value)
    $list = New-Object System.Collections.ArrayList
    if ($null -eq $Value) { return ,$list }
    if ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [string]) -and -not ($Value -is [hashtable])) {
        foreach ($el in $Value) {
            if ($null -ne $el) { [void]$list.Add($el) }
        }
    } else {
        [void]$list.Add($Value)
    }
    return ,$list
}

function Write-JsonFileUtf8 {
    param([string]$Path, $Data)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $json = $Data | ConvertTo-Json -Depth 10
    $tmpPath = "$Path.tmp.$([Guid]::NewGuid().ToString('N'))"
    [System.IO.File]::WriteAllText($tmpPath, $json, [System.Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmpPath -Destination $Path -Force
}

function Invoke-FetchUtf8 {
    param(
        [Parameter(Mandatory=$true)][string]$Url,
        [string]$Method = 'GET',
        [string]$Body = $null,
        [int]$TimeoutMs = 14000,
        [int]$MaxRetries = 2
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $lastErr = $null
    for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
        try {
            $req = [System.Net.HttpWebRequest]::Create($Url)
            $req.Method = $Method
            $req.Timeout = $TimeoutMs
            $req.ReadWriteTimeout = $TimeoutMs
            $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
            $req.Accept = 'application/json, text/html, */*;q=0.8'
            $req.Headers.Add('Accept-Language', 'vi-VN,vi;q=0.9,en;q=0.8')
            $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate

            if ($Method -eq 'POST' -and $null -ne $Body) {
                $req.ContentType = 'application/json; charset=utf-8'
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
                $req.ContentLength = $bytes.Length
                $rs = $req.GetRequestStream()
                $rs.Write($bytes, 0, $bytes.Length)
                $rs.Close()
            }

            $resp = $req.GetResponse()
            try {
                $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                return $sr.ReadToEnd()
            } finally {
                $resp.Close()
            }
        } catch {
            $lastErr = $_
            $statusCode = 0
            if ($_.Exception -is [System.Net.WebException] -and $_.Exception.Response) {
                try { $statusCode = [int]$_.Exception.Response.StatusCode } catch {}
            }
            if ($statusCode -in @(400, 401, 403, 404) -or $attempt -ge $MaxRetries) {
                throw
            }
            Start-Sleep -Milliseconds (500 * $attempt)
        }
    }
    if ($lastErr) { throw $lastErr }
}

function Scan-SingleQuery {
    param(
        [Parameter(Mandatory=$true)][string]$Query,
        [string]$ChototRegion = ''
    )

    $qEnc = [System.Uri]::EscapeDataString($Query)
    $qPlus = $qEnc -replace '%20', '+'
    $all = @()
    $sourceStats = @()

    # 1. Chợ Tốt (2nd người dùng)
    try {
        $ctUrl = "https://gateway.chotot.com/v1/public/ad-listing?cg=5000&q=$qEnc&limit=25&st=s,k"
        if (-not [string]::IsNullOrWhiteSpace($ChototRegion)) { $ctUrl += "&region_v2=$ChototRegion" }
        $raw = Invoke-FetchUtf8 -Url $ctUrl -TimeoutMs 12000
        $rows = @(Parse-ChototJson $raw)
        $all += $rows
        $sourceStats += [PSCustomObject]@{ Source = 'Chợ Tốt'; Ok = $true; RawCount = $rows.Count; Error = '' }
    } catch {
        $sourceStats += [PSCustomObject]@{ Source = 'Chợ Tốt'; Ok = $false; RawCount = 0; Error = $_.Exception.Message }
    }

    # 2. Phong Vũ (POST JSON)
    try {
        $pvBody = (@{ terminalId = 4; page = 1; pageSize = 20; query = $Query; slug = '' } | ConvertTo-Json -Compress)
        $raw = Invoke-FetchUtf8 -Url 'https://discovery.tekoapis.com/api/v2/search-skus-v2' -Method 'POST' -Body $pvBody -TimeoutMs 12000
        $rows = @(Parse-PhongVuJson $raw)
        $all += $rows
        $sourceStats += [PSCustomObject]@{ Source = 'Phong Vũ'; Ok = $true; RawCount = $rows.Count; Error = '' }
    } catch {
        $sourceStats += [PSCustomObject]@{ Source = 'Phong Vũ'; Ok = $false; RawCount = 0; Error = $_.Exception.Message }
    }

    # 3. GearVN
    try {
        $raw = Invoke-FetchUtf8 -Url "https://gearvn.com/search?type=product&q=$qPlus" -TimeoutMs 14000
        $rows = @(Parse-GearVnHtml $raw)
        $all += $rows
        $sourceStats += [PSCustomObject]@{ Source = 'GearVN'; Ok = $true; RawCount = $rows.Count; Error = '' }
    } catch {
        $sourceStats += [PSCustomObject]@{ Source = 'GearVN'; Ok = $false; RawCount = 0; Error = $_.Exception.Message }
    }

    # 4. Tân Doanh
    try {
        $raw = Invoke-FetchUtf8 -Url "https://tandoanh.vn/?s=$qPlus&post_type=product" -TimeoutMs 14000
        $rows = @(Parse-TanDoanhHtml $raw)
        $all += $rows
        $sourceStats += [PSCustomObject]@{ Source = 'Tân Doanh'; Ok = $true; RawCount = $rows.Count; Error = '' }
    } catch {
        $sourceStats += [PSCustomObject]@{ Source = 'Tân Doanh'; Ok = $false; RawCount = 0; Error = $_.Exception.Message }
    }

    # 5. KCCShop
    try {
        $raw = Invoke-FetchUtf8 -Url "https://kccshop.vn/tim?q=$qPlus" -TimeoutMs 14000
        $rows = @(Parse-KccShopHtml $raw)
        $all += $rows
        $sourceStats += [PSCustomObject]@{ Source = 'KCCShop'; Ok = $true; RawCount = $rows.Count; Error = '' }
    } catch {
        $sourceStats += [PSCustomObject]@{ Source = 'KCCShop'; Ok = $false; RawCount = 0; Error = $_.Exception.Message }
    }

    return [PSCustomObject]@{
        Listings    = $all
        SourceStats = $sourceStats
    }
}

function Fetch-VozF68Listings {
    $all = @()
    $prefixMap = @{}
    $stat = [PSCustomObject]@{ Source = 'VOZ F68'; Ok = $false; RawCount = 0; Error = '' }
    try {
        $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
        $tmpRss  = Join-Path $env:TEMP ('voz_f68_rss_' + [Guid]::NewGuid().ToString('N') + '.xml')
        $tmpHtml = Join-Path $env:TEMP ('voz_f68_html_' + [Guid]::NewGuid().ToString('N') + '.html')
        try {
            $c1 = & curl.exe -s -L --max-time 12 -A $ua -H 'Accept-Language: vi-VN,vi;q=0.9' -w '%{http_code}' -o $tmpHtml 'https://voz.vn/f/may-tinh-de-ban.68/'
            if ($c1 -eq '200' -and (Test-Path -LiteralPath $tmpHtml)) {
                $htmlTxt = [System.IO.File]::ReadAllText($tmpHtml, [System.Text.Encoding]::UTF8)
                $prefixMap = Parse-VozPrefixMap $htmlTxt
            }
            $c2 = & curl.exe -s -L --max-time 12 -A $ua -H 'Accept-Language: vi-VN,vi;q=0.9' -w '%{http_code}' -o $tmpRss 'https://voz.vn/f/may-tinh-de-ban.68/index.rss'
            if ($c2 -eq '200' -and (Test-Path -LiteralPath $tmpRss)) {
                $rssTxt = [System.IO.File]::ReadAllText($tmpRss, [System.Text.Encoding]::UTF8)
                $all = @(Parse-VozF68Rss -RssXml $rssTxt -PrefixMap $prefixMap)
                $stat.Ok = $true
                $stat.RawCount = $all.Count
            } else {
                $stat.Error = "HTTP $c2"
            }
        } finally {
            Remove-Item -LiteralPath $tmpRss, $tmpHtml -Force -ErrorAction SilentlyContinue
        }
    } catch {
        $stat.Error = $_.Exception.Message
    }
    return [PSCustomObject]@{
        Listings = $all
        Stat     = $stat
    }
}

function Convert-PsObjToHashtable {
    param($Obj)
    $ht = @{}
    if ($null -eq $Obj) { return $ht }
    foreach ($p in $Obj.PSObject.Properties) {
        $ht[$p.Name] = $p.Value
    }
    return $ht
}

function Run-FullScan {
    param(
        [Parameter(Mandatory=$true)][string]$DataDir,
        [switch]$SkipTelegram,
        [string]$OnlyItemId = ''
    )

    $watchlistPath = Join-Path $DataDir 'watchlist.json'
    $configPath    = Join-Path $DataDir 'config.json'
    $resultsPath   = Join-Path $DataDir 'results.json'
    $historyPath   = Join-Path $DataDir 'history.json'
    $notifiedPath  = Join-Path $DataDir 'notified.json'
    $ingestedPath  = Join-Path $DataDir 'ingested.json'

    $watchlist = Read-JsonFileSafe -Path $watchlistPath -Default ([PSCustomObject]@{ items = @() })
    $config    = Read-JsonFileSafe -Path $configPath -Default ([PSCustomObject]@{
        telegramBotToken = ''
        telegramChatId   = ''
        telegramEnabled  = $false
        autoScanMinutes  = 15
        minDropPercent   = 5
        chototRegion     = ''
    })
    $prevResults = Read-JsonFileSafe -Path $resultsPath -Default ([PSCustomObject]@{ items = @{} })
    $historyMap  = Convert-PsObjToHashtable (Read-JsonFileSafe -Path $historyPath -Default ([PSCustomObject]@{}))
    $notifiedMap = Convert-PsObjToHashtable (Read-JsonFileSafe -Path $notifiedPath -Default ([PSCustomObject]@{}))
    $ingestedAll = @(Read-JsonFileSafe -Path $ingestedPath -Default @())

    $nowIso = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $prevItemsMap = Convert-PsObjToHashtable $prevResults.items
    $resultItems = @{}
    foreach ($k in $prevItemsMap.Keys) { $resultItems[$k] = $prevItemsMap[$k] }

    $sentAlerts = @()
    $scanSummary = @()

    # Fetch VOZ F68 once per full scan and match against all watchlist items
    $vozRes = Fetch-VozF68Listings

    foreach ($item in @($watchlist.items)) {
        if (-not $item.enabled) { continue }
        if ($OnlyItemId -ne '' -and $item.id -ne $OnlyItemId) { continue }

        $queries = @($item.query)
        $extraQ = Get-Prop $item 'extraQueries' @()
        if ($extraQ) {
            foreach ($eq in @($extraQ)) {
                if (-not [string]::IsNullOrWhiteSpace($eq)) { $queries += [string]$eq }
            }
        }

        $rawListings = @()
        $stats = @()
        foreach ($q in $queries) {
            $res = Scan-SingleQuery -Query $q -ChototRegion ([string]$config.chototRegion)
            $rawListings += @($res.Listings)
            $stats += @($res.SourceStats)
        }

        # Append VOZ F68 listings
        if ($vozRes -and $vozRes.Listings) {
            $rawListings += @($vozRes.Listings)
        }
        if ($vozRes -and $vozRes.Stat) {
            $stats += $vozRes.Stat
        }

        # Include manually ingested items from Facebook Marketplace / Shopee / Lazada bookmarklet
        foreach ($ing in $ingestedAll) {
            $rawListings += [PSCustomObject]@{
                Id        = [string]$ing.Id
                Source    = [string]$ing.Source
                Condition = [string]$ing.Condition
                Title     = [string]$ing.Title
                Price     = [long]$ing.Price
                Url       = [string]$ing.Url
                InStock   = $true
                Location  = [string](Get-Prop $ing 'Location' '')
                PostedAt  = [string](Get-Prop $ing 'PostedAt' '')
            }
        }

        # Deduplicate by Url & filter
        $seenUrls = @{}
        $matched = @()
        foreach ($l in $rawListings) {
            if ($seenUrls.ContainsKey($l.Url)) { continue }
            if (Test-ListingMatch -Item $item -Listing $l) {
                $seenUrls[$l.Url] = $true
                $matched += $l
            }
        }

        # Sort: in-stock first, then lowest price
        $matched = @($matched | Sort-Object @{Expression={ -not $_.InStock }}, @{Expression={ [long]$_.Price }})

        $inStockList = @($matched | Where-Object { $_.InStock })
        $minNew = ($inStockList | Where-Object { $_.Condition -eq 'new' } | Select-Object -First 1)
        $min2nd = ($inStockList | Where-Object { $_.Condition -eq '2nd' } | Select-Object -First 1)
        $bestOverall = ($inStockList | Select-Object -First 1)

        # Record price history point (use ArrayList so PS 5.1 never unwraps 1-element arrays)
        if ($bestOverall) {
            $hList = if ($historyMap.ContainsKey($item.id)) { ConvertTo-ArrayList $historyMap[$item.id] } else { New-Object System.Collections.ArrayList }
            [void]$hList.Add([PSCustomObject]@{
                at       = $nowIso
                minPrice = [long]$bestOverall.Price
                source   = $bestOverall.Source
                minNew   = if ($minNew) { [long]$minNew.Price } else { $null }
                min2nd   = if ($min2nd) { [long]$min2nd.Price } else { $null }
                count    = $matched.Count
            })
            if ($hList.Count -gt 120) {
                $hList = ConvertTo-ArrayList ($hList | Select-Object -Last 120)
            }
            $historyMap[$item.id] = [object[]]$hList.ToArray()
        }

        # Evaluate Telegram alerts
        $minDrop = if ($config.minDropPercent) { [double]$config.minDropPercent } else { 5.0 }
        $alerts = @(Select-DealsToAlert -Item $item -Listings $matched -NotifiedMap $notifiedMap -MinDropPercent $minDrop)
        foreach ($al in $alerts) {
            $sentOk = $false
            if (-not $SkipTelegram -and $config.telegramEnabled -and -not [string]::IsNullOrWhiteSpace([string]$config.telegramBotToken) -and -not [string]::IsNullOrWhiteSpace([string]$config.telegramChatId)) {
                $msgHtml = Build-TelegramDealMessage -Item $item -Deal $al -Reason $al.Reason
                $sendRes = Send-TelegramMessage -BotToken ([string]$config.telegramBotToken) -ChatId ([string]$config.telegramChatId) -HtmlText $msgHtml
                $sentOk = $sendRes.Ok
            }
            if ($sentOk) {
                $notifiedMap[$al.Key] = [PSCustomObject]@{
                    price = [long]$al.Price
                    at    = $nowIso
                    title = $al.Title
                }
                $sentAlerts += $al
            }
        }

        $resultItems[$item.id] = [PSCustomObject]@{
            itemId      = $item.id
            itemName    = $item.name
            targetPrice = [long]$item.targetPrice
            scannedAt   = $nowIso
            bestPrice   = if ($bestOverall) { [long]$bestOverall.Price } else { $null }
            bestNew     = if ($minNew) { [long]$minNew.Price } else { $null }
            best2nd     = if ($min2nd) { [long]$min2nd.Price } else { $null }
            totalFound  = $matched.Count
            listings    = [object[]]@($matched)
            sourceStats = [object[]]@($stats)
        }

        $scanSummary += [PSCustomObject]@{
            ItemId   = $item.id
            Name     = $item.name
            Found    = $matched.Count
            BestNew  = if ($minNew) { [long]$minNew.Price } else { 0 }
            Best2nd  = if ($min2nd) { [long]$min2nd.Price } else { 0 }
            Alerts   = $alerts.Count
        }
    }

    Write-JsonFileUtf8 -Path $resultsPath -Data ([PSCustomObject]@{
        lastScanAt = $nowIso
        items      = $resultItems
    })
    Write-JsonFileUtf8 -Path $historyPath -Data $historyMap
    Write-JsonFileUtf8 -Path $notifiedPath -Data $notifiedMap

    return [PSCustomObject]@{
        ScannedAt  = $nowIso
        Summary    = $scanSummary
        AlertsSent = $sentAlerts.Count
    }
}
