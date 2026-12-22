<#
.SYNOPSIS
    What `check.ps1` runs as an account without administrator rights: installs, sets up, restarts and uninstalls, and
    prints one line in capitals about each. Its folder holds the zip, the installer and the music.
.PARAMETER AtHome
    Set once the variables that name folders are this account's: Start-Process hands over those of the account that asks,
    which Windows reads when a program starts, so this script starts itself again.
#>
param([Parameter(Mandatory)] [string] $Version, [switch] $AtHome)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

if (-not $AtHome) {
    $env:USERNAME = [Environment]::UserName
    $env:USERPROFILE = [Environment]::GetFolderPath('UserProfile')
    $env:APPDATA = "$env:USERPROFILE\AppData\Roaming"
    $env:LOCALAPPDATA = "$env:USERPROFILE\AppData\Local"
    $env:TEMP = $env:TMP = (New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\Temp").FullName
    powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Version $Version -AtHome
    exit $LASTEXITCODE
}

function Write-Told([string] $what, $said) {
    <# .SYNOPSIS
        The exit code of the program that ran last and everything it said. #>
    $code = $LASTEXITCODE
    $said | ForEach-Object { "| $_" }
    "$what $code"
}

function Wait-ForVisitor {
    <# .SYNOPSIS
        Lets `check.ps1`, which runs as an administrator, look at this account's server for a while. #>
    New-Item -ItemType File "$PSScriptRoot\running.txt" | Out-Null
    foreach ($attempt in 1..120) {
        if (Test-Path "$PSScriptRoot\visited.txt") { return }
        Start-Sleep -Milliseconds 500
    }
    'NOBODY CAME'
}

$folder = "$env:LOCALAPPDATA\Programs\Flaccy Server"
$program = "$folder\flaccy-server.exe"
$isAdministrator = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrator')
"user $([Environment]::UserName), administrator $isAdministrator, home $env:USERPROFILE, code page $([Text.Encoding]::Default.CodePage)"

$env:FLACCY_SERVER_FROM = $PSScriptRoot
$env:FLACCY_SERVER_VERSION = $Version
$env:FLACCY_SERVER_SETUP = 'none'
Get-Content -Raw "$PSScriptRoot\install.ps1" | Invoke-Expression
"INSTALLER $LASTEXITCODE"
$entry = (New-Object -ComObject Shell.Application).NameSpace([Environment]::GetFolderPath('Programs')).ParseName('Flaccy Server.lnk')
if ($entry) { "LINK $($entry.GetLink.Path -eq $program) $($entry.GetLink.Path) $($entry.GetLink.Arguments)" }

Write-Told SETUP (& $program setup --yes --music "$PSScriptRoot\music" --name ada --port 4646 2>&1)
$keeper = '"{0}\flaccy-serverw.exe"' -f $folder
$command = (Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run).'Flaccy Server'
"AT SIGN-IN $($command -eq $keeper) $command"
"CONFIG $(Get-Content -Raw -Encoding UTF8 "$env:APPDATA\flaccy-server\config.toml")"
Write-Told DOCTOR (& $program doctor 2>&1)
Wait-ForVisitor
Write-Told HEALTH (& $program healthcheck 2>&1)
Write-Told RESTART (& $program service restart 2>&1)
Get-Content -Encoding UTF8 "$env:LOCALAPPDATA\flaccy-server\flaccy.log" | Select-Object -Last 25 | ForEach-Object { "| $_" }
$said = powershell -NoProfile -ExecutionPolicy Bypass -File "$folder\uninstall.ps1" 2>&1
$code = $LASTEXITCODE
$said | ForEach-Object { "| $_" }
"UNINSTALL $code $(Test-Path -LiteralPath $folder)"
