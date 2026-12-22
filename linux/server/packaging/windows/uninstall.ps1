<#
.SYNOPSIS
    Removes Flaccy Server from this account. The music, the configuration and the data stay where they are.
.PARAMETER Pause
    Keeps the window open at the end, for Settings, which opens one for this script alone.
#>
param([switch] $Pause)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$name = 'Flaccy Server'
$folder = $PSScriptRoot
$startupApps = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$installedApp = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$name"

function Get-RegistryText([string] $key, [string] $value) {
    <# .SYNOPSIS
        What the registry holds, with its %names% as they were written, or nothing. #>
    if (Test-Path -LiteralPath $key) {
        (Get-Item -LiteralPath $key).GetValue($value, '', 'DoNotExpandEnvironmentNames')
    }
}

function Assert-Listed {
    <# .SYNOPSIS
        Stops a copy of this script that did not come with the server Settings lists: it would take that one's entries away. #>
    $listed = "$(Get-RegistryText $installedApp 'InstallLocation')"
    if ($listed -and $listed -ne $folder) {
        throw "the one that is installed is in $listed. Remove that one in Settings, under Installed apps; this folder you can simply delete."
    }
}

function Remove-Server {
    <# .SYNOPSIS
        Has the server stop, leave the startup apps and close the firewall behind it, then ends what still runs from here. #>
    $program = "$folder\flaccy-server.exe"
    if (Test-Path -LiteralPath $program) { & $program service remove | Out-Null }
    if ("$(Get-RegistryText $startupApps $name)".IndexOf($folder, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        Remove-ItemProperty -LiteralPath $startupApps -Name $name
    }
    $running = @(Get-Process -Name 'flaccy-serverw', 'flaccy-server' -ErrorAction SilentlyContinue |
            Where-Object { "$($_.Path)".StartsWith("$folder\", 'OrdinalIgnoreCase') })
    $running | Stop-Process -Force -ErrorAction SilentlyContinue
    $running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
}

function Remove-Programs {
    <# .SYNOPSIS
        Deletes the programs. Windows may hold one that has just ended for a moment longer; one that stays in use ends this
        while Settings still lists the server, so that the person can try again. #>
    foreach ($path in "$folder\flaccy-serverw.exe", "$folder\flaccy-server.exe") {
        foreach ($wait in 1, 3, 0) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path -LiteralPath $path)) { break }
            if (-not $wait) { throw "$path is in use. Close what uses it, then try again." }
            Start-Sleep -Seconds $wait
        }
    }
}

function Remove-FromPath {
    <# .SYNOPSIS
        Takes the folder out of the places Windows looks for programs. #>
    $listed = @("$(Get-RegistryText 'HKCU:\Environment' 'Path')" -split ';' | Where-Object { $_ })
    if ($folder -notin $listed) { return }
    $others = @($listed | Where-Object { $_ -ne $folder }) -join ';'
    New-ItemProperty -Path 'HKCU:\Environment' -Name Path -Value $others -PropertyType ExpandString -Force | Out-Null
    [Environment]::SetEnvironmentVariable('FLACCY_SERVER_INSTALLED', '1', 'User')
    [Environment]::SetEnvironmentVariable('FLACCY_SERVER_INSTALLED', $null, 'User')
}

function Remove-FromMenus {
    <# .SYNOPSIS
        Leaves the Start menu and the Installed apps in Settings, when they mean this folder. #>
    if ((Get-RegistryText $installedApp 'InstallLocation') -ne $folder) { return }
    Remove-Item -LiteralPath "$([Environment]::GetFolderPath('Programs'))\$name.lnk" -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $installedApp -Recurse
}

function Remove-Folder {
    <# .SYNOPSIS
        Deletes the rest of the download, and the folder unless something else is in it or a window is open there. #>
    $elsewhere = [IO.Path]::GetTempPath()
    Set-Location -LiteralPath $elsewhere
    [Environment]::CurrentDirectory = $elsewhere
    foreach ($file in 'README.md', 'LICENSE', 'uninstall.ps1') {
        Remove-Item -LiteralPath (Join-Path $folder $file) -Force -ErrorAction SilentlyContinue
    }
    if (-not (Get-ChildItem -LiteralPath $folder -Force)) { Remove-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue }
}

$code = 0
try {
    Assert-Listed
    Remove-Server
    Remove-Programs
    Remove-FromPath
    Remove-FromMenus
    Remove-Folder
    Write-Host "$name is removed. Your music stays where it is, and so do its configuration and data, in case you come back:"
    Write-Host "  $env:APPDATA\flaccy-server"
    Write-Host "  $env:LOCALAPPDATA\flaccy-server"
} catch {
    Write-Host "$name is not removed: $($_.Exception.GetBaseException().Message.Trim())" -ForegroundColor Red
    $code = 1
}
if ($Pause) { Read-Host 'Press Enter to close this window' | Out-Null }
exit $code
