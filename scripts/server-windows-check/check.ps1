<#
.SYNOPSIS
    One part of the check of Flaccy Server on a real Windows. `run.sh` packs it beside the zip under test, its SHA256SUMS
    and a small invented library, and `workflow.yml` runs each part as a step with a time limit of its own.
#>
param([Parameter(Mandatory)] [ValidateSet('words', 'powershell', 'pwsh', 'foreign', 'opened', 'defender', 'published')] [string] $Part)
$ErrorActionPreference = 'Continue'

$here = $PSScriptRoot
$out = (New-Item -ItemType Directory -Force "$here\out").FullName
$installer = "$here\..\linux\server\packaging\windows\install.ps1"
$folder = "$env:LOCALAPPDATA\Programs\Flaccy Server"
$program = "$folder\flaccy-server.exe"
$startupApps = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$installedApp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Flaccy Server'
$zip = Get-Item "$here\flaccy-server-*-windows-x86_64.zip"
$version = $zip.Name -replace '^flaccy-server-(.+)-windows-x86_64\.zip$', '$1'
$zipHere = @{ FLACCY_SERVER_FROM = $here; FLACCY_SERVER_VERSION = $version }
$script:failures = 0

function Write-Section([string] $title) { Write-Host "`n=== $title ===" -ForegroundColor Cyan }

function Write-Quoted($text) { $text | ForEach-Object { Write-Host "      | $_" } }

function Assert-That([string] $what, $holds) {
    if ($holds) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what" -ForegroundColor Red; $script:failures++ }
}

function Wait-Until([scriptblock] $condition, [int] $seconds = 30) {
    $until = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $until) {
        if (& $condition) { return $true }
        Start-Sleep -Milliseconds 300
    }
    $false
}

function Get-Server { @(Get-Process flaccy-server -ErrorAction SilentlyContinue) }

function Get-Keeper { @(Get-Process flaccy-serverw -ErrorAction SilentlyContinue) }

function Get-StartupCommand { (Get-ItemProperty $startupApps).'Flaccy Server' }

function Get-StartMenuEntry {
    <# .SYNOPSIS
        What the entry in the Start menu opens, or nothing when there is none. #>
    $entry = (New-Object -ComObject Shell.Application).NameSpace([Environment]::GetFolderPath('Programs')).ParseName('Flaccy Server.lnk')
    if ($entry) { "$($entry.GetLink.Path) $($entry.GetLink.Arguments)" }
}

function Test-Answers {
    & $program healthcheck 2>&1 | Out-Null
    $LASTEXITCODE -eq 0
}

function Get-UserPath {
    <# .SYNOPSIS
        The person's own PATH as it is written, its variables not filled in. #>
    (Get-Item HKCU:\Environment).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
}

function Get-PathOfNewWindow {
    $everyone = (Get-Item 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').GetValue('Path')
    "$everyone;$((Get-Item HKCU:\Environment).GetValue('Path'))"
}

function Invoke-Installer {
    <# .SYNOPSIS
        Pipes the installer into `iex` in a shell of its own, as the website's command does, and returns what it said.
        `Change` rewrites the script first, to put it before a GitHub that answers differently. #>
    param([string] $Shell, [hashtable] $Variables, [scriptblock] $Change = { param($text) $text })
    $script = "$out\installer.txt"
    Set-Content -NoNewline -Path $script -Value (& $Change (Get-Content -Raw $installer))
    Remove-Item env:FLACCY_SERVER_* -ErrorAction SilentlyContinue
    foreach ($variable in $Variables.GetEnumerator()) { Set-Item "env:$($variable.Key)" $variable.Value }
    $said = & $Shell -NoProfile -Command "Get-Content -Raw '$script' | iex; exit `$LASTEXITCODE" 2>&1
    $script:installerCode = $LASTEXITCODE
    Write-Quoted $said
    "$said"
}

function Invoke-Server {
    <# .SYNOPSIS
        Runs the installed program and returns what it said. #>
    $said = & $program @args 2>&1
    $script:serverCode = $LASTEXITCODE
    Write-Quoted $said
    "$said"
}

function Save-Screenshot([string] $name) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $bounds = [Windows.Forms.SystemInformation]::VirtualScreen
    $picture = New-Object Drawing.Bitmap $bounds.Width, $bounds.Height
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen($bounds.Location, [Drawing.Point]::Empty, $bounds.Size)
    $picture.Save("$out\$name.png")
}

function Expand-Copy {
    <# .SYNOPSIS
        Unpacks the zip the way a person who does without the installer does, and returns the folder. #>
    $copy = "$out\unpacked here"
    Remove-Item -Recurse -Force $copy -ErrorAction SilentlyContinue
    Expand-Archive $zip $copy
    $copy
}

function Test-Words {
    Write-Section 'Both scripts are plain ASCII, and PSScriptAnalyzer finds nothing'
    $rules = @{
        Rules        = @{ PSUseCompatibleSyntax = @{ Enable = $true; TargetVersions = @('5.1', '7.0') } }
        ExcludeRules = @('PSAvoidUsingWriteHost', 'PSUseShouldProcessForStateChangingFunctions', 'PSUseSingularNouns')
    }
    foreach ($name in 'install.ps1', 'uninstall.ps1') {
        $path = Join-Path (Split-Path $installer) $name
        Assert-That "$name is ASCII without a mark" (-not ([IO.File]::ReadAllBytes($path) | Where-Object { $_ -gt 127 }))
        $found = @(Invoke-ScriptAnalyzer -Path $path -Settings $rules)
        Write-Quoted ($found | ForEach-Object { "$($_.RuleName) line $($_.Line): $($_.Message)" })
        Assert-That "$name passes PSScriptAnalyzer" ($found.Count -eq 0)
    }

    Write-Section 'What it says when GitHub does not have what it wants'
    $onlyInstall = @{ FLACCY_SERVER_SETUP = 'none' }
    foreach ($shell in 'powershell', 'pwsh') {
        $said = Invoke-Installer $shell $onlyInstall { param($text) $text.Replace('windows-x86_64.zip', 'windows-none.zip') }
        Assert-That "no release with a Windows download ($shell)" ($installerCode -eq 1 -and $said -match 'GitHub lists no Flaccy Server for Windows')
        $said = Invoke-Installer $shell $onlyInstall {
            param($text) $text.Replace('api.github.com', 'api.invalid').Replace('windows-x86_64.zip', 'linux-x86_64.tar.gz')
        }
        Assert-That "the feed answers for a silent API, with the newest release that has the download ($shell)" (
            $installerCode -eq 1 -and $said -match 'Downloading Flaccy Server \d+\.\d+\.\d+' -and $said -match 'Central Directory')
    }
    $said = Invoke-Installer powershell $onlyInstall { param($text) $text.Replace('github.com', 'github.invalid') }
    Assert-That 'nobody answers' ($installerCode -eq 1 -and $said -match 'Could not ask GitHub for the newest Flaccy Server: .*Check the internet connection')
    $said = Invoke-Installer powershell ($onlyInstall + @{ FLACCY_SERVER_VERSION = '0.0.1' })
    Assert-That 'a version that never was' ($installerCode -eq 1 -and $said -match 'Could not download https://github\.com/guitaripod/flaccy/releases/download/server-v0\.0\.1/flaccy-server-0\.0\.1-windows-x86_64\.zip: .*404')
    $damaged = (New-Item -ItemType Directory -Force "$out\damaged").FullName
    Copy-Item "$here\SHA256SUMS" $damaged
    $bytes = [IO.File]::ReadAllBytes($zip)
    $bytes[1000] = $bytes[1000] -bxor 255
    [IO.File]::WriteAllBytes("$damaged\$($zip.Name)", $bytes)
    $said = Invoke-Installer powershell @{ FLACCY_SERVER_FROM = $damaged; FLACCY_SERVER_VERSION = $version; FLACCY_SERVER_SETUP = 'none' }
    Assert-That 'a damaged download is refused' ($installerCode -eq 1 -and $said -match 'does not match its published checksum' -and -not (Test-Path $folder))
    Set-Content "$damaged\SHA256SUMS" "$('0' * 64)  another.zip"
    $said = Invoke-Installer powershell @{ FLACCY_SERVER_FROM = $damaged; FLACCY_SERVER_VERSION = $version; FLACCY_SERVER_SETUP = 'none' }
    Assert-That 'and so is one without a checksum' ($installerCode -eq 1 -and $said -match 'has no published checksum' -and -not (Test-Path $folder))
    Remove-Item -Recurse $damaged
}

function Test-Install([string] $shell, [string] $pathBefore) {
    Write-Section "Install with $shell"
    Invoke-Installer $shell ($zipHere + @{ FLACCY_SERVER_SETUP = 'none' }) | Out-Null
    Assert-That 'it ends well' ($installerCode -eq 0)
    Assert-That 'the programs are there' (@(Get-ChildItem $folder -Name | Sort-Object) -join ' ' -eq 'flaccy-server.exe flaccy-serverw.exe LICENSE README.md uninstall.ps1')
    Assert-That 'the path gained the folder and kept the rest as written' ((Get-UserPath) -eq "$pathBefore;$folder")
    Assert-That 'the path still fills in its variables' ((Get-Item HKCU:\Environment).GetValueKind('Path') -eq 'ExpandString')
    Assert-That 'no helper variable stays' (-not [Environment]::GetEnvironmentVariable('FLACCY_SERVER_INSTALLED', 'User'))
    $found = cmd /c "set `"PATH=$(Get-PathOfNewWindow)`" && flaccy-server --version"
    Assert-That "a new window finds it: $found" ($found -match [regex]::Escape($version))
    Assert-That "the Start menu opens $(Get-StartMenuEntry)" ((Get-StartMenuEntry) -eq "$program setup")
    $listed = Get-ItemProperty $installedApp
    Assert-That "Settings lists it with $($listed.EstimatedSize) KB" ($listed.DisplayVersion -eq $version -and $listed.EstimatedSize -gt 1000 -and $listed.NoModify -eq 1)
    Assert-That 'nothing runs yet' (-not (Get-Server) -and -not (Get-Keeper))
    Assert-That 'nothing is left in Temp' (-not (Get-ChildItem $env:TEMP -Filter 'flaccy-server-*'))
}

function Test-Setup {
    Write-Section 'Set up'
    $said = Invoke-Server setup --yes --music "$here\music" --name marta
    Assert-That 'setup ends well' ($serverCode -eq 0)
    Assert-That 'it found the five songs outside the recycle bin' ($said -match 'Found 5 songs in 2 albums')
    Assert-That 'it is ready' ($said -match 'ready\.')
    Assert-That 'one keeper and one server run' ((Get-Keeper).Count -eq 1 -and (Get-Server).Count -eq 1)
    Assert-That 'neither has a window' (-not (@(Get-Keeper; Get-Server) | Where-Object { $_.MainWindowHandle -ne 0 }))
    Assert-That "it starts at sign-in: $(Get-StartupCommand)" ((Get-StartupCommand) -eq "`"$folder\flaccy-serverw.exe`"")
    $rule = Get-NetFirewallRule -DisplayName 'Flaccy Server' -ErrorAction SilentlyContinue
    Assert-That 'the firewall lets devices in' ($rule -and $rule.Action -eq 'Allow' -and $rule.Enabled -eq 'True')
    Invoke-Server doctor | Out-Null
    Assert-That "doctor is content (exit $serverCode)" ($serverCode -eq 0)
    Invoke-Server healthcheck | Out-Null
    Assert-That 'healthcheck' ($serverCode -eq 0)
    Invoke-Server status | Out-Null
}

function Test-Playing {
    Write-Section 'It plays'
    $secret = [regex]::Match((& $program key add 'the check' 2>&1 | Out-String), '\b[A-Za-z0-9_-]{24,}\b').Value
    $ask = { param($call, $more = '') "http://127.0.0.1:4545/rest/$call`?apiKey=$secret&v=1.16.1&c=check&f=json$more" }
    $songs = { @((Invoke-RestMethod (& $ask 'search3' '&query=&songCount=50')).'subsonic-response'.searchResult3.song) }
    $found = & $songs
    Write-Quoted ($found | ForEach-Object { "$($_.artist) / $($_.album) / $($_.title) ($($_.suffix), $($_.path))" })
    Assert-That 'five songs, their names intact' ($found.Count -eq 5 -and $found.title -contains 'Yö & päivä' -and $found.artist -contains 'Ada & Jörg Ensemble')
    $flac = $found | Where-Object suffix -EQ flac | Select-Object -First 1
    Invoke-WebRequest (& $ask 'stream' "&id=$($flac.id)&format=raw") -OutFile "$out\played.flac"
    $played = (Get-FileHash "$out\played.flac").Hash
    Assert-That 'the original arrives byte for byte' (Get-ChildItem "$here\music" -Recurse -Filter *.flac | Where-Object { (Get-FileHash -LiteralPath $_.FullName).Hash -eq $played })
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Invoke-WebRequest (& $ask 'stream' "&id=$($flac.id)&format=mp3&maxBitRate=128") -OutFile "$out\played.mp3"
    Assert-That "a song is converted ($($watch.ElapsedMilliseconds) ms)" ((ffprobe -v error -show_entries format=format_name -of csv=p=0 "$out\played.mp3") -eq 'mp3')
    Copy-Item (Get-ChildItem "$here\music" -Recurse -Filter *.mp3 | Select-Object -First 1) "$here\music\Added later.mp3"
    Assert-That 'a song added now shows up by itself' (Wait-Until { (& $songs).Count -eq 6 } 60)
    Remove-Item "$here\music\Added later.mp3"
    Assert-That 'and leaves again' (Wait-Until { (& $songs).Count -eq 5 } 60)
}

function Test-Running {
    Write-Section 'It keeps running'
    $before = (Get-Server).Id
    Stop-Process -Id $before -Force
    Assert-That 'a server that dies is started again' (Wait-Until { (Get-Server) -and (Get-Server).Id -ne $before } 20)
    Assert-That 'and answers' (Wait-Until { Test-Answers } 20)
    Invoke-Server service stop | Out-Null
    Assert-That 'service stop ends both' (Wait-Until { -not (Get-Server) -and -not (Get-Keeper) } 5)
    Invoke-Server service start | Out-Null
    Assert-That 'service start brings it back, and who reads what it says is not kept waiting' (Wait-Until { Test-Answers } 20)
    $before = (Get-Server).Id
    $said = Invoke-Server service restart
    Assert-That 'service restart comes back once the new one answers' ($serverCode -eq 0 -and $said -match 'Restarted' -and (Get-Server).Id -ne $before -and (Test-Answers))
    $before = (Get-Server).Id
    $config = "$env:APPDATA\flaccy-server\config.toml"
    $text = Get-Content -Raw $config
    Set-Content -NoNewline -LiteralPath $config -Value "$text`nport = twelve"
    $said = Invoke-Server service restart
    Assert-That 'a configuration with a mistake is said, and the server is left alone' ($serverCode -eq 1 -and $said -match 'config\.toml' -and (Get-Server).Id -eq $before)
    Set-Content -NoNewline -LiteralPath $config -Value $text
    Assert-That 'doctor and healthcheck agree' ((Test-Answers) -and (Invoke-Server doctor) -match 'serving on')
}

function Test-Update([string] $shell, [string] $pathBefore) {
    Write-Section "Update with $shell while it runs"
    $before = (Get-Server).Id
    $said = Invoke-Installer $shell $zipHere
    Assert-That 'it ends well and runs again' ($installerCode -eq 0 -and $said -match "Flaccy Server $([regex]::Escape($version)) is running" -and (Get-Server).Count -eq 1 -and (Get-Server).Id -ne $before)
    Assert-That 'the path did not grow' ((Get-UserPath) -eq "$pathBefore;$folder")
    $held = [IO.File]::Open("$folder\README.md", 'Open', 'Read', 'None')
    $said = Invoke-Installer $shell $zipHere
    $held.Dispose()
    Assert-That 'an update that cannot replace a file says so and the server runs again' ($installerCode -eq 1 -and $said -match 'Could not replace the programs' -and (Test-Answers))
    Assert-That 'and leaves nothing half done behind' (-not (Get-ChildItem $folder -Filter *.new))
    $before = (Get-Server).Id
    $held = [IO.File]::Open("$folder\README.md.new", 'Create', 'Write', 'None')
    $said = Invoke-Installer $shell $zipHere
    $held.Dispose()
    Remove-Item "$folder\README.md.new"
    Assert-That 'an update that cannot even write leaves the running server alone' ($installerCode -eq 1 -and $said -match 'Could not write to .* Nothing was changed' -and (Get-Server).Id -eq $before)
    $said = Invoke-Server setup --yes
    Assert-That 'a second setup only prints a new code' ($serverCode -eq 0 -and $said -match 'stays as it is' -and $said -match 'already running' -and $said -match 'flaccy://')
}

function Test-Copy {
    Write-Section 'A copy unpacked by hand'
    $copy = Expand-Copy
    $said = powershell -NoProfile -ExecutionPolicy Bypass -File "$copy\uninstall.ps1" 2>&1
    $code = $LASTEXITCODE
    Write-Quoted $said
    Assert-That 'its uninstaller leaves the installed server alone' ($code -eq 1 -and "$said" -match [regex]::Escape($folder) -and (Test-Path $installedApp) -and (Get-StartupCommand) -and (Test-Answers))
    Invoke-Server service remove | Out-Null
    Write-Quoted (& "$copy\flaccy-server.exe" setup --yes 2>&1)
    Assert-That "it can be set up instead: $(Get-StartupCommand)" ((Get-StartupCommand) -like '*unpacked here*' -and (Get-Keeper).Path -like '*unpacked here*')
    $said = Invoke-Installer powershell ($zipHere + @{ FLACCY_SERVER_SETUP = 'yes' })
    Assert-That 'and makes way for the installed one' ($installerCode -eq 0 -and (Get-StartupCommand) -eq "`"$folder\flaccy-serverw.exe`"" -and (Get-Keeper).Path -eq "$folder\flaccy-serverw.exe" -and (Test-Answers))
    netsh advfirewall firewall delete rule name=all program="$copy\flaccy-server.exe" | Out-Null
    Remove-Item -Recurse -Force $copy
}

function Invoke-Uninstaller {
    <# .SYNOPSIS
        Runs the command Settings runs, without its last question. #>
    $said = cmd /c "$((Get-ItemProperty $installedApp).UninstallString -replace ' -Pause$', '') 2>&1"
    $script:uninstallerCode = $LASTEXITCODE
    Write-Quoted $said
    "$said"
}

function Test-Uninstall([string] $pathBefore) {
    Write-Section 'Uninstall the way Settings does'
    $held = [IO.File]::Open($program, 'Open', 'Read', 'Read')
    $said = Invoke-Uninstaller
    $held.Dispose()
    Assert-That 'a program in use is named, and Settings keeps the entry for another try' ($uninstallerCode -eq 1 -and $said -match 'flaccy-server\.exe is in use' -and (Test-Path $installedApp) -and (Test-Path "$folder\uninstall.ps1"))
    Invoke-Uninstaller | Out-Null
    Assert-That 'it ends well' ($uninstallerCode -eq 0)
    Assert-That 'nothing runs' (-not (Get-Server) -and -not (Get-Keeper))
    Assert-That 'the programs are gone' (-not (Test-Path $folder))
    Assert-That 'the path is as it was' ((Get-UserPath) -eq $pathBefore)
    Assert-That 'Settings, the Start menu and the startup apps are clean' (-not (Test-Path $installedApp) -and -not (Get-StartMenuEntry) -and -not (Get-StartupCommand))
    Assert-That 'the firewall is closed' (-not (Get-NetFirewallRule -DisplayName 'Flaccy Server' -ErrorAction SilentlyContinue))
    Assert-That 'configuration and data stay' ((Test-Path "$env:APPDATA\flaccy-server\config.toml") -and (Test-Path "$env:LOCALAPPDATA\flaccy-server\library.sqlite"))
}

function Test-WholeLife([string] $shell) {
    <# .SYNOPSIS
        From a computer without the server to one without it again, everything done through `shell`. #>
    $path = "%USERPROFILE%\keeps its percent signs;$(Get-UserPath)".TrimEnd(';')
    New-ItemProperty HKCU:\Environment -Name Path -Value $path -PropertyType ExpandString -Force | Out-Null
    Test-Install $shell $path
    Test-Setup
    Test-Playing
    Test-Running
    Test-Update $shell $path
    Test-Copy
    Test-Uninstall $path
    Copy-Item "$env:LOCALAPPDATA\flaccy-server\flaccy.log" "$out\flaccy-$shell.log" -ErrorAction SilentlyContinue
    Remove-Item -Recurse -Force "$env:APPDATA\flaccy-server", "$env:LOCALAPPDATA\flaccy-server"
    New-ItemProperty HKCU:\Environment -Name Path -Value ($path -replace '^[^;]*;?', '') -PropertyType ExpandString -Force | Out-Null
}

function Test-ForeignAccount {
    Write-Section 'An account with foreign letters in its name and no administrator rights'
    $name = "J$([char]0xF6)rg $([char]0x41A)$([char]0x438)$([char]0x442)"
    $public = (New-Item -ItemType Directory -Force "$env:PUBLIC\flaccy check").FullName
    Copy-Item $zip, "$here\SHA256SUMS", "$here\as-other-user.ps1", $installer $public
    Copy-Item -Recurse "$here\music" $public
    $password = ConvertTo-SecureString "Aa1!$([Guid]::NewGuid())" -AsPlainText -Force
    New-LocalUser -Name $name -Password $password | Out-Null
    Add-LocalGroupMember -Group Users -Member $name -ErrorAction SilentlyContinue
    $told = "$public\told.txt"
    $other = Start-Process powershell -PassThru -LoadUserProfile -WorkingDirectory $public `
        -Credential (New-Object Management.Automation.PSCredential $name, $password) `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$public\as-other-user.ps1`" -Version $version" `
        -RedirectStandardOutput $told -RedirectStandardError "$public\problems.txt"
    if (Wait-Until { (Test-Path "$public\running.txt") -or $other.HasExited } 270) { Test-Neighbour }
    New-Item -ItemType File -Force "$public\visited.txt" | Out-Null
    Assert-That 'it comes to an end' ($other.WaitForExit(60000))
    if (-not $other.HasExited) { Stop-Process -Id $other.Id -Force }
    $said = Get-Content -Encoding UTF8 $told
    Write-Quoted $said
    Write-Quoted (Get-Content "$public\problems.txt")
    Assert-That 'it installs' ($said -contains 'INSTALLER 0')
    Assert-That 'the Start menu entry finds the program' ("$said" -match 'LINK True')
    Assert-That 'setup ends well' ($said -contains 'SETUP 0')
    Assert-That 'it finds the songs' ("$said" -match 'Found 5 songs')
    Assert-That 'it starts at sign-in' ("$said" -match 'AT SIGN-IN True')
    Assert-That 'it still runs after an administrator stopped their own' ($said -contains 'HEALTH 0')
    Assert-That 'it runs after a restart' ($said -contains 'RESTART 0')
    Assert-That 'it leaves nothing' ($said -contains 'UNINSTALL 0 False')
    Get-Process flaccy-serverw, flaccy-server -ErrorAction SilentlyContinue | Stop-Process -Force
}

function Test-Neighbour {
    <# .SYNOPSIS
        What an administrator on the same PC does to the server of the other account: nothing. #>
    $before = (Get-Keeper).Id
    $own = "$(Expand-Copy)\flaccy-server.exe"
    Write-Quoted (& $own service stop 2>&1)
    Assert-That 'stopping my own server leaves the other one running' ($before -and (Get-Keeper).Id -eq $before)
    $said = & $own setup --yes --music "$here\music" --name marta --port 4646 2>&1
    $code = $LASTEXITCODE
    Write-Quoted $said
    Assert-That 'its port is not taken for mine' ($code -eq 1 -and "$said" -match 'Port 4646 is in use by another Flaccy Server\. Run `flaccy-server setup --port 4647`')
}

function Test-DoubleClick {
    Write-Section 'A double click on the unpacked program'
    $copy = Expand-Copy
    $opened = Start-Process "$copy\flaccy-server.exe" -PassThru
    Start-Sleep -Seconds 5
    Assert-That 'its window stays and asks' (-not $opened.HasExited)
    Save-Screenshot 'double-click'
    if (-not $opened.HasExited) { $opened.Kill() }
    $opened.WaitForExit(5000) | Out-Null
    Remove-Item -Recurse -Force $copy
}

function Test-Defender {
    Write-Section 'Windows Defender'
    $defender = Get-Item "$env:ProgramData\Microsoft\Windows Defender\Platform\*\MpCmdRun.exe", "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -ErrorAction SilentlyContinue | Select-Object -Last 1
    Write-Quoted (& $defender -SignatureUpdate 2>&1 | Select-Object -Last 3)
    $copy = Expand-Copy
    foreach ($file in "$copy\flaccy-server.exe", "$copy\flaccy-serverw.exe", $zip.FullName, (Resolve-Path $installer).Path) {
        Write-Quoted (& $defender -Scan -ScanType 3 -File $file -DisableRemediation 2>&1)
        Assert-That "it has nothing against $(Split-Path -Leaf $file)" ($LASTEXITCODE -eq 0)
    }
    Remove-Item -Recurse -Force $copy
}

function Test-Published {
    Write-Section 'The command the website gives'
    $env:FLACCY_SERVER_SETUP = 'none'
    $said = powershell -NoProfile -Command 'irm https://midgarcorp.cc/flaccy/server.ps1 | iex; exit $LASTEXITCODE' 2>&1
    $code = $LASTEXITCODE
    Write-Quoted $said
    Assert-That 'it ends well' ($code -eq 0)
    Assert-That "it installs $(& $program --version)" ($LASTEXITCODE -eq 0)
    Invoke-Server setup --yes --music "$here\music" --name marta | Out-Null
    Assert-That 'it runs' ($serverCode -eq 0 -and (Test-Answers))
}

Write-Host "$([Environment]::OSVersion.VersionString), PowerShell $($PSVersionTable.PSVersion), Windows PowerShell $(powershell -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'), user $env:USERNAME"
switch ($Part) {
    'words' { Test-Words }
    'foreign' { Test-ForeignAccount }
    'opened' { Test-DoubleClick }
    'defender' { Test-Defender }
    'published' { Test-Published }
    default { Test-WholeLife $Part }
}
Write-Host "`n$failures failed"
exit [Math]::Min($failures, 1)
