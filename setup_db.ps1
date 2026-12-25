# One-time setup. Asks for the "postgres" password you chose in the installer,
# then creates the "energy" database and an "energy_loader" login that owns it.
# The loader's random password is saved in .energy_pgpass in your user folder, outside OneDrive.
$ErrorActionPreference = 'Stop'
$psql = 'C:\Program Files\PostgreSQL\17\bin\psql.exe'
$passFile = Join-Path $env:USERPROFILE '.energy_pgpass'

$bytes = New-Object byte[] 24
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$env:ENERGY_LOADER_PW = -join ($bytes | ForEach-Object { $_.ToString('x2') })
try {
    $connected = $false
    for ($try = 1; $try -le 3 -and -not $connected; $try++) {
        $login = Get-Credential -UserName 'postgres' -Message "PostgreSQL password from the installer (try $try of 3)"
        if (-not $login) { throw 'Cancelled.' }
        $env:PGPASSWORD = $login.GetNetworkCredential().Password
        if (-not $env:PGPASSWORD) { Write-Host 'The password was empty.'; continue }
        & $psql -X -q -w -h localhost -U postgres -d postgres -c 'SELECT 1' | Out-Null
        $connected = $LASTEXITCODE -eq 0
    }
    if (-not $connected) { throw 'Could not log in to PostgreSQL.' }

    & $psql -X -w -h localhost -U postgres -d postgres -v ON_ERROR_STOP=1 -f (Join-Path $PSScriptRoot 'sql\00_database.sql')
    if ($LASTEXITCODE -ne 0) { throw 'Setup failed; see the message above.' }
    [IO.File]::WriteAllText($passFile, "localhost:5432:energy:energy_loader:$env:ENERGY_LOADER_PW`n")
    Write-Host 'Done: database "energy" is ready.' -ForegroundColor Green
} finally {
    Remove-Item Env:ENERGY_LOADER_PW, Env:PGPASSWORD -ErrorAction SilentlyContinue
}
