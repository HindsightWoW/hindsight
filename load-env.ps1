# Loads the keys in .env into this terminal only.
# Usage, from the project folder:   . .\load-env.ps1
$envFile = Join-Path $PSScriptRoot ".env"
if (-not (Test-Path $envFile)) { Write-Host "No .env found. Copy .env.example to .env and add your keys."; return }
Get-Content $envFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -and -not $line.StartsWith("#") -and $line.Contains("=")) {
        $name, $value = $line.Split("=", 2)
        Set-Item -Path "env:$($name.Trim())" -Value $value.Trim()
    }
}
foreach ($k in "WCL_CLIENT_ID", "WCL_CLIENT_SECRET") {
    $state = if ((Get-Item "env:$k" -ErrorAction SilentlyContinue).Value) { "set" } else { "MISSING" }
    Write-Host "$k is $state"
}