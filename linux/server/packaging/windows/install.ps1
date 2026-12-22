<#
.SYNOPSIS
    Installs Flaccy Server for the person who runs this, or updates it, and sets it up.
.DESCRIPTION
    irm https://midgarcorp.cc/flaccy/server.ps1 | iex

    The programs go to %LOCALAPPDATA%\Programs\Flaccy Server, so nobody has to be an administrator. Running this again
    updates them and starts the server again; the music, the configuration and the data stay as they are.

    FLACCY_SERVER_VERSION  installs this version instead of the newest, such as 1.7.0
    FLACCY_SERVER_FROM     takes the download and its SHA256SUMS from this folder instead of GitHub
    FLACCY_SERVER_SETUP    "yes" sets up with every default and asks nothing, "none" leaves the setup to you
#>
& {
    Set-StrictMode -Version 3.0
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $PSNativeCommandUseErrorActionPreference = $false

    $name = 'Flaccy Server'
    $releases = 'https://github.com/guitaripod/flaccy/releases'
    $folder = "$env:LOCALAPPDATA\Programs\$name"
    $program = "$folder\flaccy-server.exe"
    $startupApps = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $installedApps = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'

    function Get-RegistryText([string] $key, [string] $value) {
        <# .SYNOPSIS
            What the registry holds, with its %names% as they were written, or nothing. #>
        if (Test-Path -LiteralPath $key) {
            (Get-Item -LiteralPath $key).GetValue($value, '', 'DoNotExpandEnvironmentNames')
        }
    }

    function Get-Reason([Management.Automation.ErrorRecord] $problem) {
        <# .SYNOPSIS
            Why something failed, in Windows' own words and as one sentence. #>
        "$($problem.Exception.GetBaseException().Message.Trim().TrimEnd('.'))."
    }

    function Assert-Computer {
        <# .SYNOPSIS
            Stops on a computer the programs do not run on, before anything is downloaded. #>
        if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
            throw "This PC lets PowerShell run only what its administrator approved. Ask them to install $name from $releases."
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $windows = [Environment]::OSVersion.Version
        if (-not [Environment]::Is64BitOperatingSystem -or $windows.Major -lt 10) {
            throw "$name needs a 64-bit Windows 10 or Windows 11. This PC runs $([Environment]::OSVersion.VersionString)."
        }
        $isArm = 'ARM64' -in $env:PROCESSOR_ARCHITECTURE, $env:PROCESSOR_ARCHITEW6432
        if ($isArm -and $windows.Build -lt 22000) {
            throw "On a PC with an ARM processor $name needs Windows 11. This one runs $([Environment]::OSVersion.VersionString)."
        }
    }

    function Invoke-Patiently([scriptblock] $request) {
        <# .SYNOPSIS
            Runs a request up to three times, since GitHub now and then answers too late. #>
        foreach ($wait in 2, 5, 0) {
            try {
                return & $request
            } catch {
                if (-not $wait) { throw }
                Start-Sleep -Seconds $wait
            }
        }
    }

    function Get-Archive([string] $version) {
        <# .SYNOPSIS
            What the download of a release is called. #>
        "flaccy-server-$version-windows-x86_64.zip"
    }

    function Get-Address([string] $version, [string] $file) {
        <# .SYNOPSIS
            Where GitHub keeps a file of a release. #>
        "$releases/download/server-v$version/$file"
    }

    function Test-Download([string] $address) {
        <# .SYNOPSIS
            Whether there is a file at an address. #>
        try {
            Invoke-WebRequest -UseBasicParsing -Method Head -Uri $address | Out-Null
            $true
        } catch {
            $false
        }
    }

    function Find-ListedVersion {
        <# .SYNOPSIS
            The newest finished release with a download for Windows, or nothing when GitHub's list names none or does not
            come: it answers only so many of these questions an hour for one address. #>
        try {
            $listed = Invoke-Patiently { Invoke-RestMethod -UseBasicParsing -Uri 'https://api.github.com/repos/guitaripod/flaccy/releases?per_page=100' }
            $listed |
                Where-Object { $_.tag_name -match '^server-v\d+\.\d+\.\d+$' -and -not $_.draft -and -not $_.prerelease } |
                Where-Object { @($_.assets | ForEach-Object { $_.name }) -like '*-windows-x86_64.zip' } |
                ForEach-Object { [version] $_.tag_name.Substring(8) } |
                Sort-Object |
                Select-Object -Last 1
        } catch {
            $null
        }
    }

    function Find-NewestVersion {
        <# .SYNOPSIS
            The version to install. Where the list says nothing the feed of releases does, which has no limit but does not
            tell what a release holds, so the newest ones are asked for their download. #>
        $newest = Find-ListedVersion
        if (-not $newest) {
            try {
                $feed = Invoke-Patiently { (Invoke-WebRequest -UseBasicParsing -Uri "$releases.atom").Content }
            } catch {
                throw "Could not ask GitHub for the newest ${name}: $(Get-Reason $_) Check the internet connection, then run this again."
            }
            $newest = [regex]::Matches($feed, '/releases/tag/server-v(\d+\.\d+\.\d+)"') |
                ForEach-Object { [version] $_.Groups[1].Value } |
                Sort-Object -Descending |
                Where-Object { Test-Download (Get-Address $_ (Get-Archive $_)) } |
                Select-Object -First 1
        }
        if (-not $newest) { throw "GitHub lists no $name for Windows at the moment. Try again later, or look at $releases." }
        "$newest"
    }

    function Save-Download([string] $file, [string] $destination) {
        <# .SYNOPSIS
            Puts one file of the release where it is wanted. #>
        if ($env:FLACCY_SERVER_FROM) {
            Copy-Item -LiteralPath (Join-Path $env:FLACCY_SERVER_FROM $file) -Destination $destination
            return
        }
        $address = Get-Address $version $file
        try {
            Invoke-Patiently { Invoke-WebRequest -UseBasicParsing -Uri $address -OutFile $destination }
        } catch {
            $checked = if ($env:FLACCY_SERVER_VERSION) { 'that there is such a version and an internet connection' } else { 'the internet connection' }
            throw "Could not download ${address}: $(Get-Reason $_) Check $checked, then run this again."
        }
    }

    function Get-Sha256([string] $path) {
        <# .SYNOPSIS
            The checksum of a file, the way SHA256SUMS writes it. #>
        $stream = [IO.File]::OpenRead($path)
        $hash = [Security.Cryptography.SHA256]::Create()
        try {
            [BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-', '').ToLowerInvariant()
        } finally {
            $hash.Dispose()
            $stream.Dispose()
        }
    }

    function Get-Programs([string] $destination) {
        <# .SYNOPSIS
            Downloads the release, checks it against its published checksum and unpacks it. #>
        $archive = Get-Archive $version
        $zip = Join-Path $destination $archive
        $sums = Join-Path $destination 'SHA256SUMS'
        Save-Download $archive $zip
        Save-Download 'SHA256SUMS' $sums
        $expected = Get-Content -LiteralPath $sums | Where-Object { $_.EndsWith(" $archive") } | ForEach-Object { $_.Split(' ')[0] }
        if (-not $expected) { throw "Version $version has no published checksum for $archive, so it cannot be checked. Nothing was changed." }
        if ((Get-Sha256 $zip) -ne $expected) {
            throw 'The download is damaged: it does not match its published checksum. Nothing was changed; run this again.'
        }
        $unpacked = Join-Path $destination 'programs'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $unpacked)
        $unpacked
    }

    function Assert-Runs([string] $candidate) {
        <# .SYNOPSIS
            Starts the new program once before it replaces a working one: antivirus programs and Smart App Control refuse
            programs they do not know, and only starting it shows that. #>
        try {
            $answer = & $candidate --version
            if ($LASTEXITCODE -ne 0) { throw "it ended with code $LASTEXITCODE" }
        } catch {
            throw "$name does not start on this PC: $(Get-Reason $_) Nothing was changed. If Smart App Control or an antivirus program holds it back, Windows Security shows that under App & browser control and Virus & threat protection."
        }
        if ("$answer" -notlike "*$version*") { throw "The download calls itself '$answer', not $version. Nothing was changed." }
    }

    function Stop-Server {
        <# .SYNOPSIS
            Ends the server that runs from this folder, what keeps it running first. #>
        foreach ($process in 'flaccy-serverw', 'flaccy-server') {
            $running = @(Get-Process -Name $process -ErrorAction SilentlyContinue |
                    Where-Object { "$($_.Path)".StartsWith("$folder\", 'OrdinalIgnoreCase') })
            $running | Stop-Process -Force -ErrorAction SilentlyContinue
            $running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
        }
    }

    function Copy-Programs([string] $unpacked) {
        <# .SYNOPSIS
            Puts the new programs beside the ones there, with .new behind their names, while the server still runs. A full
            disk is noticed here, where it costs nothing. #>
        try {
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            Get-ChildItem -LiteralPath $unpacked | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination "$folder\$($_.Name).new" -Force }
        } catch {
            throw "Could not write to ${folder}: $(Get-Reason $_) Nothing was changed."
        }
    }

    function Switch-Programs {
        <# .SYNOPSIS
            Puts the new programs in place of the old ones. Windows may hold one that has just ended for a moment longer. #>
        try {
            Invoke-Patiently {
                Get-ChildItem -LiteralPath $folder -Filter '*.new' |
                    ForEach-Object { Move-Item -LiteralPath $_.FullName -Destination "$folder\$($_.BaseName)" -Force }
            }
        } catch {
            throw "Could not replace the programs in ${folder}: $(Get-Reason $_) Close what uses them, then run this again."
        }
    }

    function Add-ToPath {
        <# .SYNOPSIS
            Lets the person type flaccy-server in this window and in every new one. Setting a variable and taking it back
            makes Windows tell the programs that are open. #>
        if ($folder -notin ($env:Path -split ';')) { $env:Path = "$env:Path;$folder" }
        $listed = @("$(Get-RegistryText 'HKCU:\Environment' 'Path')" -split ';' | Where-Object { $_ })
        if ($folder -in $listed) { return }
        New-ItemProperty -Path 'HKCU:\Environment' -Name Path -Value (($listed + $folder) -join ';') -PropertyType ExpandString -Force | Out-Null
        [Environment]::SetEnvironmentVariable('FLACCY_SERVER_INSTALLED', '1', 'User')
        [Environment]::SetEnvironmentVariable('FLACCY_SERVER_INSTALLED', $null, 'User')
    }

    function Add-ToStartMenu {
        <# .SYNOPSIS
            A place to click for the code that adds another device; the server runs without it. Explorer fills in an empty
            shortcut here, because the usual way, WScript.Shell, fails where the person's name has letters foreign to the
            language of the PC. #>
        try {
            $menu = [Environment]::GetFolderPath('Programs')
            New-Item -ItemType File -Force -Path "$menu\$name.lnk" | Out-Null
            $shortcut = (New-Object -ComObject Shell.Application).NameSpace($menu).ParseName("$name.lnk").GetLink
            $shortcut.Path = $program
            $shortcut.Arguments = 'setup'
            $shortcut.Description = 'Shows a code that adds a device'
            $shortcut.Save()
        } catch {
            Write-Host "It is not in the Start menu: $(Get-Reason $_) ``flaccy-server setup`` does what the entry there would."
        }
    }

    function Add-ToInstalledApps {
        <# .SYNOPSIS
            Lists it under Installed apps in Settings, where a person looks for the way to remove a program. #>
        $powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $size = (Get-ChildItem -LiteralPath $folder -File | Measure-Object -Property Length -Sum).Sum
        $key = New-Item -Path $installedApps -Name $name -Force
        $texts = @{
            DisplayName     = $name
            DisplayVersion  = $version
            DisplayIcon     = $program
            Publisher       = 'Midgar Oy'
            URLInfoAbout    = 'https://midgarcorp.cc/flaccy/server'
            InstallLocation = $folder
            UninstallString = "`"$powershell`" -NoProfile -ExecutionPolicy Bypass -File `"$folder\uninstall.ps1`" -Pause"
        }
        foreach ($text in $texts.GetEnumerator()) { $key.SetValue($text.Key, $text.Value, 'String') }
        foreach ($number in @{ NoModify = 1; NoRepair = 1; EstimatedSize = [int] ($size / 1KB) }.GetEnumerator()) {
            $key.SetValue($number.Key, $number.Value, 'DWord')
        }
        $key.Dispose()
    }

    function Test-SetUp {
        <# .SYNOPSIS
            Whether a server from this folder was set up before, so that Windows starts it when the person signs in. #>
        "$(Get-RegistryText $startupApps $name)".IndexOf($folder, [StringComparison]::OrdinalIgnoreCase) -ge 0
    }

    function Start-Server {
        <# .SYNOPSIS
            Starts the server that was set up here before, or sets it up. One that runs from another folder, unpacked by
            hand, makes way first, or the setup would leave it running and at the next sign-in too. #>
        if (Test-SetUp) {
            & $program service restart | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "$name $version is installed, but it does not run." }
            Write-Host "$name $version is running. Open $name in the Start menu for a code that adds another device."
            return
        }
        if ($env:FLACCY_SERVER_SETUP -eq 'none') { return }
        if (Get-RegistryText $startupApps $name) { & $program service stop | Out-Null }
        if ($env:FLACCY_SERVER_SETUP -eq 'yes') { & $program setup --yes } else { & $program setup }
    }

    function Resume-Server {
        <# .SYNOPSIS
            Lets the server that was set up here run again after an update that failed on the way. #>
        if ((Test-SetUp) -and (Test-Path -LiteralPath $program)) { & $program service start | Out-Null }
    }

    $work = $null
    $isStopped = $false
    $global:LASTEXITCODE = 0
    try {
        Assert-Computer
        $version = if ($env:FLACCY_SERVER_VERSION) { $env:FLACCY_SERVER_VERSION } else { Find-NewestVersion }
        Write-Host "Downloading $name $version..."
        $work = Join-Path ([IO.Path]::GetTempPath()) "flaccy-server-$([Guid]::NewGuid())"
        New-Item -ItemType Directory -Path $work | Out-Null
        $unpacked = Get-Programs $work
        Assert-Runs (Join-Path $unpacked 'flaccy-server.exe')
        Copy-Programs $unpacked
        $isStopped = $true
        Stop-Server
        Switch-Programs
        Add-ToPath
        Add-ToStartMenu
        Add-ToInstalledApps
        Write-Host "Installed in $folder."
        Write-Host ''
        $isStopped = $false
        Start-Server
    } catch {
        Write-Host (Get-Reason $_) -ForegroundColor Red
        if ($isStopped) { Resume-Server }
        $global:LASTEXITCODE = 1
    } finally {
        Remove-Item -Path "$folder\*.new" -Force -ErrorAction SilentlyContinue
        if ($work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
