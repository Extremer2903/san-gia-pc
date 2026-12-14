Set-StrictMode -Version Latest

function Escape-HtmlText {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return $Text.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
}

function Format-Vnd {
    param([long]$Amount)
    if ($Amount -le 0) { return 'N/A' }
    return ([string]::Format([System.Globalization.CultureInfo]::GetCultureInfo('vi-VN'), '{0:N0} đ', $Amount))
}

function Build-TelegramDealMessage {
    param(
        [Parameter(Mandatory=$true)]$Item,
        [Parameter(Mandatory=$true)]$Deal,
        [string]$Reason = 'Deal mới đạt ngưỡng'
    )

    $badge = if ($Deal.Condition -eq '2nd') { '[2ND NGƯỜI DÙNG]' } else { '[HÀNG MỚI]' }
    $title = Escape-HtmlText $Deal.Title
    $source = Escape-HtmlText $Deal.Source
    $itemName = Escape-HtmlText $Item.name
    $reasonEsc = Escape-HtmlText $Reason
    $priceText = Format-Vnd ([long]$Deal.Price)
    $locVal = if ($null -ne $Deal.PSObject.Properties['Location']) { [string]$Deal.Location } else { '' }
    $locLine = if (-not [string]::IsNullOrWhiteSpace($locVal)) { "`n📍 Khu vực: " + (Escape-HtmlText $locVal) } else { '' }
    $prevLine = ''
    $prevVal = if ($null -ne $Deal.PSObject.Properties['PrevPrice'] -and $Deal.PrevPrice) { [long]$Deal.PrevPrice } else { [long]0 }
    if ($prevVal -gt 0 -and $prevVal -ne [long]$Deal.Price) {
        $diff = [long]$Deal.Price - $prevVal
        $pct = [math]::Round(($diff / [double]$prevVal) * 100, 1)
        $prevLine = "`n📉 Trước đó: " + (Format-Vnd $prevVal) + " ($pct%)"
    }
    $targetVal = if ($null -ne $Item.PSObject.Properties['targetPrice'] -and $Item.targetPrice) { [long]$Item.targetPrice } else { [long]0 }
    $targetLine = if ($targetVal -gt 0) {
        "`n🎯 Ngưỡng săn: " + (Format-Vnd $targetVal)
    } else { '' }
    $urlEsc = Escape-HtmlText $Deal.Url

    return @"
🔥 <b>$badge $itemName</b>
📌 <b>$reasonEsc</b>
💰 Giá: <b>$priceText</b>$prevLine$targetLine
🏪 Nguồn: $source$locLine
📝 $title
🔗 <a href="$urlEsc">Mở link xem / mua ngay</a>
"@
}

function Send-TelegramMessage {
    param(
        [Parameter(Mandatory=$true)][string]$BotToken,
        [Parameter(Mandatory=$true)][string]$ChatId,
        [Parameter(Mandatory=$true)][string]$HtmlText,
        [switch]$DryRun
    )

    if ([string]::IsNullOrWhiteSpace($BotToken) -or [string]::IsNullOrWhiteSpace($ChatId)) {
        return [PSCustomObject]@{ Ok = $false; Error = 'Chưa cấu hình Bot Token hoặc Chat ID' }
    }

    $payload = @{
        chat_id                  = $ChatId.Trim()
        text                     = $HtmlText
        parse_mode               = 'HTML'
        disable_web_page_preview = $false
    } | ConvertTo-Json -Depth 4 -Compress

    if ($DryRun) {
        return [PSCustomObject]@{ Ok = $true; DryRun = $true; Payload = $payload }
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $uri = "https://api.telegram.org/bot$($BotToken.Trim())/sendMessage"
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $resp = Invoke-RestMethod -Uri $uri -Method Post -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 15
        if ($resp -and $resp.ok) {
            return [PSCustomObject]@{ Ok = $true; MessageId = $resp.result.message_id; Error = '' }
        }
        return [PSCustomObject]@{ Ok = $false; Error = 'Telegram API trả về ok=false' }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message }
    }
}
