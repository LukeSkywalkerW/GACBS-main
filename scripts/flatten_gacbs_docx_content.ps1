param(
    [string]$InputPath =
        "docs/gacbs_project_method_summary_content.json",
    [string]$OutputPath =
        "docs/gacbs_project_method_summary_flat.json"
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$inputFullPath = if ([IO.Path]::IsPathRooted($InputPath)) {
    $InputPath
} else {
    Join-Path $repositoryRoot $InputPath
}
$outputFullPath = if ([IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath
} else {
    Join-Path $repositoryRoot $OutputPath
}

$source = Get-Content -LiteralPath $inputFullPath -Raw |
    ConvertFrom-Json
$items = [System.Collections.ArrayList]::new()

[void]$items.Add([ordered]@{
    type = "paragraph"
    text = $source.subtitle
})

foreach ($section in $source.sections) {
    [void]$items.Add([ordered]@{
        type = "heading"
        text = $section.heading
        level = [int]$section.level
    })
    foreach ($content in $section.content) {
        if ($content.type -eq "paragraph") {
            [void]$items.Add([ordered]@{
                type = "paragraph"
                text = $content.text
            })
        } elseif ($content.type -eq "list") {
            foreach ($item in $content.items) {
                [void]$items.Add([ordered]@{
                    type = "paragraph"
                    text = "• $item"
                })
            }
        } elseif ($content.type -eq "table") {
            [void]$items.Add([ordered]@{
                type = "paragraph"
                text = ($content.headers -join " ｜ ")
            })
            foreach ($row in $content.rows) {
                $parts = @()
                for ($index = 0; $index -lt $row.Count; ++$index) {
                    $parts += "$($content.headers[$index])：$($row[$index])"
                }
                [void]$items.Add([ordered]@{
                    type = "paragraph"
                    text = "• " + ($parts -join "；")
                })
            }
        }
    }
}

$items | ConvertTo-Json -Depth 8 |
    Set-Content -LiteralPath $outputFullPath -Encoding utf8
Write-Host "Wrote flattened DOCX content: $outputFullPath"
