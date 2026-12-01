[CmdletBinding()]
param(
    [string] $XcodeXip,
    [switch] $PrepareOnly,
    [ValidateSet('prepare', 'build')]
    [string] $Mode = 'build'
)

$ErrorActionPreference = 'Stop'
$sourceDir = (Get-Item -LiteralPath "$PSScriptRoot/..").FullName
$cache = Join-Path $sourceDir '.build/windows-tools'
$distro = 'LegadoIPA'

function Get-WSLPath([string] $Path) {
    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $linuxPath = & wsl.exe -d $distro -u root --cd / --exec wslpath -a $resolved
    if ($LASTEXITCODE -ne 0) { throw "Cannot resolve $resolved in WSL distribution $distro." }
    return $linuxPath.Trim()
}

function Get-BuildInput([string] $Path, [string] $Url, [string] $Hash) {
    if ((Test-Path -LiteralPath $Path -PathType Leaf) -and
        (Get-FileHash -LiteralPath $Path).Hash -eq $Hash) { return }

    $download = "$Path.$PID.download"
    try {
        & curl.exe --fail --location --silent --show-error --retry 2 --output $download $Url
        if ($LASTEXITCODE -ne 0) { throw "Download failed for $Url" }
        if ((Get-FileHash -LiteralPath $download).Hash -ne $Hash) { throw "SHA-256 mismatch for $Url" }
        Move-Item -LiteralPath $download -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download }
    }
}

if ($PrepareOnly) { $Mode = 'prepare' }
# Windows PowerShell must decode the UTF-8 path printed by wslpath even when
# an archive or checkout is stored under a non-ASCII directory name.
$consoleEncoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $outputDir = Join-Path $sourceDir 'output/main'
    $source = Get-WSLPath $sourceDir
    $output = "$source/output/main"
    $arguments = @("$source/scripts/wsl-ipa/build.sh", $Mode, $source, $output)
    if ($XcodeXip) {
        if (-not (Test-Path -LiteralPath $XcodeXip -PathType Leaf)) {
            throw "Xcode archive does not exist: $XcodeXip"
        }
        $arguments += Get-WSLPath $XcodeXip
    }

    [void](New-Item -ItemType Directory -Path $cache -Force)
    Get-BuildInput (Join-Path $cache 'upstream-v0.1.18-resources.ipa') `
        'https://github.com/Aminark/legado-ios/releases/download/v0.1.18/legado-ios-v0.1.18-build33-unsigned.ipa' `
        'e63a7a9a5e7ed99424456a08d527d63579f4051f37cfa9c16f3c49bc273d94bf'

    if ($Mode -eq 'build') { [void](New-Item -ItemType Directory -Path $outputDir -Force) }
    & wsl.exe -d $distro -u root --cd / --exec bash @arguments
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    if ($Mode -eq 'build') { Write-Output "IPA: $outputDir\legado-ios-wsl-unsigned.ipa" }
} finally {
    [Console]::OutputEncoding = $consoleEncoding
}
