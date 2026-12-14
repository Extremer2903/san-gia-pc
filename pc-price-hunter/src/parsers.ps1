Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Web

function Get-Prop {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $Default }
    return $p.Value
}

function Decode-HtmlText {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $clean = $Text -replace '<[^>]+>', ' '
    $clean = [System.Net.WebUtility]::HtmlDecode($clean)
    $clean = ($clean -replace '\s+', ' ').Trim()
    return $clean
}

function Parse-VndNumber {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return [long]0 }
    $m = [regex]::Matches($Text, '\b\d{1,3}(?:[.,]\d{3}){1,3}\b|\b\d{5,9}\b')
    if ($m.Count -eq 0) { return [long]0 }
    $digits = ($m[$m.Count - 1].Value -replace '[^\d]', '')
    $val = [long]0
    if ([long]::TryParse($digits, [ref]$val)) { return $val }
    return [long]0
}

$script:GlobalJunkKeywords = @(
    'combo', 'trọn bộ', 'full bộ', 'bộ pc', 'pc gaming', 'thùng máy',
    'case máy', 'thanh lý case', 'thu mua', 'tìm mua', 'cần mua',
    'mua xác', 'cho thuê'
)

function Normalize-SearchText {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return ' ' }
    $s = $Text.ToLowerInvariant().Replace([string][char]0x0111, 'd')
    $norm = $s.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $norm.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$sb.Append($ch)
        }
    }
    $s = $sb.ToString()
    $s = [regex]::Replace($s, '(?<=\d)(?=[a-z])|(?<=[a-z])(?=\d)', ' ')
    $s = [regex]::Replace($s, '[^a-z0-9]+', ' ').Trim()
    if ($s -eq '') { return ' ' }
    return " $s "
}

function Test-HasKeyword {
    param([string]$NormTitle, [string]$Keyword)
    $k = Normalize-SearchText $Keyword
    if ($k -eq ' ') { return $true }
    return $NormTitle.Contains($k)
}

function Test-ListingMatch {
    param(
        [Parameter(Mandatory=$true)]$Item,
        [Parameter(Mandatory=$true)]$Listing
    )

    if (-not $Listing -or [string]::IsNullOrWhiteSpace((Get-Prop $Listing 'Title' ''))) { return $false }
    $price = [long](Get-Prop $Listing 'Price' 0)
    if ($price -le 0) { return $false }

    $minP = [long](Get-Prop $Item 'minPrice' 0)
    $maxP = [long](Get-Prop $Item 'maxPrice' 0)
    if ($minP -gt 0 -and $price -lt $minP) { return $false }
    if ($maxP -gt 0 -and $price -gt $maxP) { return $false }

    $titleLower = ([string]$Listing.Title).ToLowerInvariant()
    $normTitle = Normalize-SearchText ([string]$Listing.Title)

    $inc = Get-Prop $Item 'includeKeywords' @()
    if ($inc) {
        foreach ($kw in @($inc)) {
            $k = ([string]$kw).Trim()
            if ($k -ne '' -and -not (Test-HasKeyword $normTitle $k) -and -not $titleLower.Contains($k.ToLowerInvariant())) { return $false }
        }
    }

    $any = Get-Prop $Item 'anyKeywords' @()
    if ($any -and @($any).Count -gt 0) {
        $matchedAny = $false
        foreach ($kw in @($any)) {
            $k = ([string]$kw).Trim()
            if ($k -ne '' -and ((Test-HasKeyword $normTitle $k) -or $titleLower.Contains($k.ToLowerInvariant()))) {
                $matchedAny = $true
                break
            }
        }
        if (-not $matchedAny) { return $false }
    }

    $exc = @()
    $itemExc = Get-Prop $Item 'excludeKeywords' @()
    if ($itemExc) { $exc += @($itemExc) }
    $exc += $script:GlobalJunkKeywords
    foreach ($kw in $exc) {
        $k = ([string]$kw).Trim()
        if ($k -ne '' -and ((Test-HasKeyword $normTitle $k) -or $titleLower.Contains($k.ToLowerInvariant()))) { return $false }
    }

    return $true
}

function Parse-ChototJson {
    param([AllowEmptyString()][string]$JsonText)
    $results = @()
    if ([string]::IsNullOrWhiteSpace($JsonText)) { return $results }
    try { $obj = $JsonText | ConvertFrom-Json } catch { return $results }
    $ads = Get-Prop $obj 'ads' $null
    if (-not $ads) { return $results }

    foreach ($ad in @($ads)) {
        $price = [long]0
        $pRaw = Get-Prop $ad 'price' $null
        if ($null -ne $pRaw) { [void][long]::TryParse([string]$pRaw, [ref]$price) }
        $title = ([string](Get-Prop $ad 'subject' '')).Trim()
        $listId = [string](Get-Prop $ad 'list_id' '')
        if ([string]::IsNullOrWhiteSpace($title) -or $price -le 0 -or [string]::IsNullOrWhiteSpace($listId)) { continue }

        $area = [string](Get-Prop $ad 'area_name' '')
        $region = [string](Get-Prop $ad 'region_name' '')
        $loc = (@($area, $region) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ', '
        $posted = [string](Get-Prop $ad 'date' '')

        $eltCond = [string](Get-Prop $ad 'elt_condition' '')
        $cond = if ($eltCond -eq '1') { 'new' } else { '2nd' }

        $results += [PSCustomObject]@{
            Id        = "chotot:$listId"
            Source    = 'Chợ Tốt'
            Condition = $cond
            Title     = $title
            Price     = $price
            Url       = "https://www.chotot.com/$listId.htm"
            InStock   = $true
            Location  = $loc
            PostedAt  = $posted
        }
    }
    return $results
}

function Parse-PhongVuJson {
    param([AllowEmptyString()][string]$JsonText)
    $results = @()
    if ([string]::IsNullOrWhiteSpace($JsonText)) { return $results }
    try { $obj = $JsonText | ConvertFrom-Json } catch { return $results }
    $data = Get-Prop $obj 'data' $null
    $products = Get-Prop $data 'products' $null
    if (-not $products) { return $results }

    foreach ($p in @($products)) {
        $title = ([string](Get-Prop $p 'name' '')).Trim()
        $price = [long]0
        $lp = Get-Prop $p 'latestPrice' $null
        if ($null -ne $lp) { [void][long]::TryParse([string]$lp, [ref]$price) }
        if ($price -le 0) {
            $sp = Get-Prop $p 'supplierRetailPrice' $null
            if ($null -ne $sp) { [void][long]::TryParse([string]$sp, [ref]$price) }
        }
        $canon = ([string](Get-Prop $p 'canonical' '')).TrimStart('/')
        if ([string]::IsNullOrWhiteSpace($title) -or $price -le 0 -or [string]::IsNullOrWhiteSpace($canon)) { continue }

        $inStock = $true
        $sellable = Get-Prop $p 'sellable' $true
        if ($sellable -eq $false) { $inStock = $false }
        $avail = Get-Prop $p 'totalAvailable' $null
        if ($null -ne $avail -and [string]$avail -eq '0') { $inStock = $false }

        $sku = [string](Get-Prop $p 'sku' $canon)
        $results += [PSCustomObject]@{
            Id        = "phongvu:$sku"
            Source    = 'Phong Vũ'
            Condition = 'new'
            Title     = $title
            Price     = $price
            Url       = "https://phongvu.vn/$canon"
            InStock   = $inStock
            Location  = 'Toàn quốc'
            PostedAt  = ''
        }
    }
    return $results
}

function Parse-GearVnHtml {
    param([AllowEmptyString()][string]$Html)
    $results = @()
    if ([string]::IsNullOrWhiteSpace($Html)) { return $results }

    $cards = [regex]::Matches($Html, '(?is)<a[^>]*class="[^"]*product-card[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>')
    foreach ($c in $cards) {
        $href = $c.Groups[1].Value.Trim()
        $inner = $c.Groups[2].Value
        if (-not $href.StartsWith('/products/') -and -not $href.StartsWith('http')) { continue }
        $url = if ($href.StartsWith('http')) { $href } else { "https://gearvn.com$href" }

        $title = ''
        $mH = [regex]::Match($inner, '(?is)<h[234][^>]*>(.*?)</h[234]>')
        if ($mH.Success) { $title = Decode-HtmlText $mH.Groups[1].Value }
        if ([string]::IsNullOrWhiteSpace($title)) {
            $mAlt = [regex]::Match($inner, '(?is)<img[^>]*alt="([^"]+)"')
            if ($mAlt.Success) { $title = Decode-HtmlText $mAlt.Groups[1].Value }
        }

        $plain = Decode-HtmlText $inner
        $cutIdx = $plain.IndexOf('Mua kèm')
        $priceArea = if ($cutIdx -gt 0) { $plain.Substring(0, $cutIdx) } else { $plain }
        $pm = [regex]::Matches($priceArea, '(\d{1,3}(?:\.\d{3}){1,3})\s*[đ₫]')
        $price = [long]0
        if ($pm.Count -gt 0) {
            $digits = ($pm[$pm.Count - 1].Groups[1].Value -replace '[^\d]', '')
            [void][long]::TryParse($digits, [ref]$price)
        }
        if ([string]::IsNullOrWhiteSpace($title) -or $price -le 0) { continue }

        $inStock = -not ($plain -match '(?i)hết hàng|liên hệ')
        $results += [PSCustomObject]@{
            Id        = "gearvn:$href"
            Source    = 'GearVN'
            Condition = 'new'
            Title     = $title
            Price     = $price
            Url       = $url
            InStock   = $inStock
            Location  = 'TP.HCM / HN'
            PostedAt  = ''
        }
    }
    return $results
}

function Parse-TanDoanhHtml {
    param([AllowEmptyString()][string]$Html)
    $results = @()
    if ([string]::IsNullOrWhiteSpace($Html)) { return $results }

    $parts = [regex]::Split($Html, '(?=<div[^>]*class="[^"]*product-small\s+col\b)')
    foreach ($blk in $parts) {
        if ($blk -notmatch 'woocommerce-loop-product__title') { continue }
        $mTitle = [regex]::Match($blk, '(?is)<a[^>]*href="([^"]+)"[^>]*class="[^"]*woocommerce-loop-product__title[^"]*"[^>]*>(.*?)</a>')
        if (-not $mTitle.Success) {
            $mTitle = [regex]::Match($blk, '(?is)<a[^>]*class="[^"]*woocommerce-loop-product__title[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>')
        }
        if (-not $mTitle.Success) { continue }

        $url = $mTitle.Groups[1].Value.Trim()
        $title = Decode-HtmlText $mTitle.Groups[2].Value

        $price = [long]0
        $mIns = [regex]::Match($blk, '(?is)<ins[^>]*>.*?<bdi>(.*?)</bdi>.*?</ins>')
        if ($mIns.Success) {
            $price = Parse-VndNumber (Decode-HtmlText $mIns.Groups[1].Value)
        } else {
            $mBdi = [regex]::Match($blk, '(?is)<span[^>]*class="[^"]*woocommerce-Price-amount[^"]*"[^>]*>.*?<bdi>(.*?)</bdi>')
            if ($mBdi.Success) {
                $price = Parse-VndNumber (Decode-HtmlText $mBdi.Groups[1].Value)
            }
        }
        if ([string]::IsNullOrWhiteSpace($title) -or $price -le 0) { continue }

        $inStock = -not ($blk -match '\boutofstock\b')
        $results += [PSCustomObject]@{
            Id        = "tandoanh:$url"
            Source    = 'Tân Doanh'
            Condition = 'new'
            Title     = $title
            Price     = $price
            Url       = $url
            InStock   = $inStock
            Location  = 'TP.HCM'
            PostedAt  = ''
        }
    }
    return $results
}

function Parse-KccShopHtml {
    param([AllowEmptyString()][string]$Html)
    $results = @()
    if ([string]::IsNullOrWhiteSpace($Html)) { return $results }

    $parts = [regex]::Split($Html, '(?=<div[^>]*data-type="product")')
    foreach ($blk in $parts) {
        if ($blk -notmatch 'data-type="product"') { continue }
        $mLink = [regex]::Match($blk, '(?is)<a[^>]*href="([^"]+)"[^>]*class="p-img"')
        if (-not $mLink.Success) { $mLink = [regex]::Match($blk, '(?is)<a[^>]*href="([^"]+)"[^>]*>\s*<h3[^>]*class="[^"]*p-name') }
        $mName = [regex]::Match($blk, '(?is)<h3[^>]*class="[^"]*p-name[^"]*"[^>]*>(.*?)</h3>')
        $mPrice = [regex]::Match($blk, '(?is)<p[^>]*class="[^"]*p-price[^"]*"[^>]*>(.*?)</p>')
        if (-not $mLink.Success -or -not $mName.Success -or -not $mPrice.Success) { continue }

        $href = $mLink.Groups[1].Value.Trim()
        $url = if ($href.StartsWith('http')) { $href } else { "https://kccshop.vn$href" }
        $title = Decode-HtmlText $mName.Groups[1].Value
        $price = Parse-VndNumber (Decode-HtmlText $mPrice.Groups[1].Value)
        if ([string]::IsNullOrWhiteSpace($title) -or $price -le 0) { continue }

        $inStock = -not ($blk -match '(?i)hết hàng|liên hệ')
        $results += [PSCustomObject]@{
            Id        = "kccshop:$href"
            Source    = 'KCCShop'
            Condition = 'new'
            Title     = $title
            Price     = $price
            Url       = $url
            InStock   = $inStock
            Location  = 'Toàn quốc'
            PostedAt  = ''
        }
    }
    return $results
}

function Parse-VozPrice {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return [long]0 }
    # Strip phone numbers and dates like 05/29, 08/2026 so they never confuse price matching
    $clean = $Text -replace '\b0\d{8,10}\b', ' ' -replace '\b\d{1,2}/\d{2,4}\b', ' '

    # 1) Patterns like 4tr5, 4tr55, 4tr500, 11tr, 4m8, 1m4, 15m (avoid B550M -> require whitespace/start/punctuation before digits)
    $mTr = [regex]::Matches($clean, '(?i)(?:^|[\s:(\-+~])(\d{1,2})\s*(?:tr|triệu|m|củ)(?:\s*(\d{1,3}))?(?=$|[\s,.)/!+\-đ₫])')
    if ($mTr.Count -gt 0) {
        $last = $mTr[$mTr.Count - 1]
        $major = [long]$last.Groups[1].Value
        $minorStr = $last.Groups[2].Value
        $val = $major * 1000000
        if (-not [string]::IsNullOrEmpty($minorStr)) {
            if ($minorStr.Length -eq 1) { $val += ([long]$minorStr * 100000) }
            elseif ($minorStr.Length -eq 2) { $val += ([long]$minorStr * 10000) }
            else { $val += ([long]$minorStr * 1000) }
        }
        return [long]$val
    }

    # 2) Decimal millions like 4.8tr, 4,5m, 1.5 triệu, 11.5 củ
    $mDec = [regex]::Matches($clean, '(?i)(?:^|[\s:(\-+~])(\d{1,2})[.,](\d{1,2})\s*(?:tr|triệu|m|củ)(?=$|[\s,.)/!+\-đ₫])')
    if ($mDec.Count -gt 0) {
        $last = $mDec[$mDec.Count - 1]
        $num = [double]($last.Groups[1].Value + '.' + $last.Groups[2].Value)
        return [long][math]::Round($num * 1000000)
    }

    # 3) Thousands with k: 1800k, 1.400k, 4,800k, 1500k (ignore bus 3k2 -> 3k2 has digit after k)
    $mK = [regex]::Matches($clean, '(?i)(?:^|[\s:(\-+~])(\d{1,2}[.,]\d{3}|\d{3,5})\s*k(?=$|[\s,.)/!+\-đ₫])')
    if ($mK.Count -gt 0) {
        $last = $mK[$mK.Count - 1]
        $digits = ($last.Groups[1].Value -replace '[^\d]', '')
        $val = [long]0
        if ([long]::TryParse($digits, [ref]$val)) { return ($val * 1000) }
    }

    # 4) Full dotted VND like 4.800.000 or 11,000,000
    $mFull = [regex]::Matches($clean, '(?:^|[\s:(\-+~])(\d{1,2}(?:[.,]\d{3}){2})(?=$|[\s,.)/!+\-đ₫vn])')
    if ($mFull.Count -gt 0) {
        $digits = ($mFull[$mFull.Count - 1].Groups[1].Value -replace '[^\d]', '')
        $val = [long]0
        if ([long]::TryParse($digits, [ref]$val)) { return $val }
    }

    return [long]0
}

function Parse-VozPrefixMap {
    param([AllowEmptyString()][string]$Html)
    $map = @{}
    if ([string]::IsNullOrWhiteSpace($Html)) { return $map }
    $blocks = [regex]::Matches($Html, '(?is)<div class="structItem-title"[^>]*>(.*?)</div>')
    foreach ($b in $blocks) {
        $inner = $b.Groups[1].Value
        $mTid = [regex]::Match($inner, '/t/[^"/]+\.(\d+)/')
        if (-not $mTid.Success) { continue }
        $tid = $mTid.Groups[1].Value
        $mLbl = [regex]::Match($inner, '(?is)<span class="label[^"]*"[^>]*>(.*?)</span>')
        if ($mLbl.Success) {
            $map[$tid] = (Decode-HtmlText $mLbl.Groups[1].Value)
        }
    }
    return $map
}

function Parse-VozF68Rss {
    param(
        [AllowEmptyString()][string]$RssXml,
        [hashtable]$PrefixMap = @{}
    )
    $results = @()
    if ([string]::IsNullOrWhiteSpace($RssXml)) { return $results }
    try {
        [xml]$doc = $RssXml
    } catch { return $results }

    $channel = $doc.SelectSingleNode('//channel')
    if ($null -eq $channel) { return $results }
    $items = @($channel.SelectNodes('item'))

    $buyOrNonSalePattern = '(?i)^\s*(tìm mua|cần mua|mua\b|tìm kèo|giao lưu|trade\b|wtt\b|wtb\b|nội quy|nhờ tư vấn|hỏi\b)|cần tìm mua|cần tìm combo|cần trade\b'

    foreach ($it in $items) {
        $titleNode = $it.SelectSingleNode('title')
        $linkNode  = $it.SelectSingleNode('link')
        $dateNode  = $it.SelectSingleNode('pubDate')
        $encNode   = $it.SelectSingleNode('*[local-name()="encoded"]')

        $threadTitle = if ($titleNode) { Decode-HtmlText $titleNode.InnerText } else { '' }
        $rawLink     = if ($linkNode) { ($linkNode.InnerText).Trim() } else { '' }
        $cleanUrl    = ($rawLink -replace '\?.*$', '')
        if ([string]::IsNullOrWhiteSpace($threadTitle) -or [string]::IsNullOrWhiteSpace($cleanUrl)) { continue }

        # Skip buying / trade / rules threads
        if ($threadTitle -match $buyOrNonSalePattern) { continue }

        $tid = ''
        $mTid = [regex]::Match($cleanUrl, '\.(\d+)/?$')
        if ($mTid.Success) { $tid = $mTid.Groups[1].Value }

        $loc = 'VOZ F68'
        if ($tid -ne '' -and $PrefixMap.ContainsKey($tid)) {
            $pf = $PrefixMap[$tid]
            $loc = switch ($pf) {
                'SG' { 'TP.HCM (VOZ SG)' }
                'HN' { 'Hà Nội (VOZ HN)' }
                'TQ' { 'Toàn quốc (VOZ TQ)' }
                default { "VOZ ($pf)" }
            }
        }

        $posted = ''
        if ($dateNode) {
            try {
                $dt = [DateTimeOffset]::Parse($dateNode.InnerText).ToOffset([TimeSpan]::FromHours(7))
                $posted = $dt.ToString('dd/MM HH:mm')
            } catch { $posted = $dateNode.InnerText }
        }

        $rawHtmlBody = if ($encNode) { $encNode.InnerText } else { '' }
        # Split body into logical lines preserving line breaks from <br>, </p>, </div>, </li>
        $withNl = $rawHtmlBody -replace '(?i)<br\s*/?>|</p>|</div>|</li>', "`n"
        $plainLines = @($withNl -split "`n" | ForEach-Object { Decode-HtmlText $_ } | Where-Object { $_.Length -ge 4 })

        # Skip if body itself clearly states wanting to buy
        $firstBodyText = ($plainLines | Select-Object -First 3) -join ' '
        if ($firstBodyText -match '(?i)mình cần tìm|cần tìm mua|cần mua\b|tìm mua\b|cần trade\b') { continue }

        $lineIdx = 0
        $emittedFromLines = $false
        foreach ($ln in $plainLines) {
            if ($ln -match '(?i)đã bán|đã bay|\bsold\b|tạm gạch|đã gạch') { continue }
            $p = Parse-VozPrice $ln
            if ($p -ge 500000 -and $p -le 50000000) {
                $lineIdx++
                $emittedFromLines = $true
                $shortLine = if ($ln.Length -gt 140) { $ln.Substring(0, 140) + '...' } else { $ln }
                $results += [PSCustomObject]@{
                    Id        = "voz:${tid}:L${lineIdx}"
                    Source    = 'VOZ F68'
                    Condition = '2nd'
                    Title     = "$shortLine | [$threadTitle]"
                    Price     = $p
                    Url       = "$cleanUrl#L$lineIdx"
                    InStock   = $true
                    Location  = $loc
                    PostedAt  = $posted
                }
            }
        }

        # Fallback: single-item post where price is in thread title or whole body
        if (-not $emittedFromLines) {
            $pTitle = Parse-VozPrice $threadTitle
            if ($pTitle -le 0) { $pTitle = Parse-VozPrice ($plainLines -join ' ') }
            if ($pTitle -ge 500000 -and $pTitle -le 50000000) {
                $results += [PSCustomObject]@{
                    Id        = "voz:${tid}:T"
                    Source    = 'VOZ F68'
                    Condition = '2nd'
                    Title     = $threadTitle
                    Price     = $pTitle
                    Url       = $cleanUrl
                    InStock   = $true
                    Location  = $loc
                    PostedAt  = $posted
                }
            }
        }
    }
    return $results
}

function Select-DealsToAlert {
    param(
        [Parameter(Mandatory=$true)]$Item,
        [Parameter(Mandatory=$true)][array]$Listings,
        [Parameter(Mandatory=$true)][hashtable]$NotifiedMap,
        [double]$MinDropPercent = 5.0
    )

    $alertCond = ([string](Get-Prop $Item 'alertCondition' 'any')).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($alertCond)) { $alertCond = 'any' }

    $alerts = @()
    foreach ($l in $Listings) {
        if (-not (Get-Prop $l 'InStock' $true)) { continue }
        $cond = ([string](Get-Prop $l 'Condition' '')).Trim().ToLowerInvariant()
        if ($alertCond -in @('new', '2nd') -and $cond -ne $alertCond) { continue }

        $price = [long](Get-Prop $l 'Price' 0)
        $target = [long](Get-Prop $Item 'targetPrice' 0)
        $isBelowTarget = ($target -gt 0 -and $price -le $target)
        $isNew2nd = ($cond -eq '2nd' -and (Get-Prop $Item 'alertAllNew2nd' $false) -eq $true)
        if (-not $isBelowTarget -and -not $isNew2nd) { continue }

        $key = "$($Item.id)|$($l.Id)"
        $reason = ''
        $prevPrice = [long]0

        if (-not $NotifiedMap.ContainsKey($key)) {
            if ($isBelowTarget -and $cond -eq '2nd') { $reason = 'Hàng 2nd đạt ngưỡng giá săn!' }
            elseif ($isBelowTarget -and $cond -eq 'new') { $reason = 'Hàng mới đạt ngưỡng giá săn!' }
            elseif ($isBelowTarget) { $reason = 'Đạt ngưỡng giá mục tiêu!' }
            else { $reason = 'Tin 2nd người dùng MỚI đăng' }
        } else {
            $prevPrice = [long](Get-Prop $NotifiedMap[$key] 'price' 0)
            if ($prevPrice -gt 0 -and $price -lt $prevPrice) {
                $dropPct = (($prevPrice - $price) / [double]$prevPrice) * 100.0
                if ($dropPct -ge $MinDropPercent) {
                    $reason = ("Giảm thêm {0:N1}% so với lần trước!" -f $dropPct)
                }
            }
        }

        if ($reason -ne '') {
            $alerts += [PSCustomObject]@{
                Key       = $key
                Id        = $l.Id
                Source    = $l.Source
                Condition = $l.Condition
                Title     = $l.Title
                Price     = $price
                PrevPrice = $prevPrice
                Url       = $l.Url
                Location  = [string](Get-Prop $l 'Location' '')
                Reason    = $reason
            }
        }
    }
    return $alerts
}
