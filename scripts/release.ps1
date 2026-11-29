param(
  [ValidateSet('none', 'patch', 'minor', 'major')]
  [string]$Bump = 'none',
  [string]$Title = '',
  [string[]]$Notes = @(),
  [switch]$SkipTests,
  [switch]$SkipWeb,
  [switch]$SkipApk
)

$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$pubspecPath = Join-Path $Root 'pubspec.yaml'
$appVersionPath = Join-Path $Root 'lib\config\app_version.dart'
$changelogPath = Join-Path $Root 'CHANGELOG.md'

$pubspecRaw = Get-Content $pubspecPath -Raw
$verMatch = [regex]::Match($pubspecRaw, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
if (-not $verMatch.Success) {
  throw 'Failed to parse version: X.Y.Z+B from pubspec.yaml'
}

[int]$maj = $verMatch.Groups[1].Value
[int]$min = $verMatch.Groups[2].Value
[int]$pat = $verMatch.Groups[3].Value
[int]$bld = $verMatch.Groups[4].Value

if ($Bump -ne 'none') {
  switch ($Bump) {
    'patch' { $pat++ }
    'minor' { $min++; $pat = 0 }
    'major' { $maj++; $min = 0; $pat = 0 }
  }
  $bld++
}

$semVer = "$maj.$min.$pat"
$fullVer = "$semVer+$bld"
$today = Get-Date -Format 'yyyy-MM-dd'

if ($Bump -ne 'none') {
  $updatedPubspec = [regex]::Replace(
    $pubspecRaw,
    '(?m)^version:\s*\d+\.\d+\.\d+\+\d+\s*$',
    "version: $fullVer",
    1
  )
  [System.IO.File]::WriteAllText($pubspecPath, $updatedPubspec)

  $appVerRaw = Get-Content $appVersionPath -Raw
  $appVerRaw = [regex]::Replace($appVerRaw, "static const String version = '[^']+';", "static const String version = '$semVer';")
  $appVerRaw = [regex]::Replace($appVerRaw, "static const int buildNumber = \d+;", "static const int buildNumber = $bld;")

  if ($Title.Trim().Length -gt 0) {
    $noteItems = if ($Notes.Count -gt 0) { $Notes } else { @('Pembaruan dan perbaikan aplikasi.') }
    $escapedTitle = $Title.Replace("'", "\'")
    $notesDart = ($noteItems | ForEach-Object { "        '" + $_.Replace("'", "\'") + "'," }) -join "`r`n"
    $newEntry = @"
    ReleaseEntry(
      version: '$fullVer',
      date: '$today',
      title: '$escapedTitle',
      notes: [
$notesDart
      ],
    ),
"@
    $appVerRaw = $appVerRaw.Replace("static const List<ReleaseEntry> releases = [`r`n", "static const List<ReleaseEntry> releases = [`r`n$newEntry`r`n")
    if (-not $appVerRaw.Contains($fullVer)) {
      $appVerRaw = $appVerRaw.Replace("static const List<ReleaseEntry> releases = [`n", "static const List<ReleaseEntry> releases = [`n$newEntry`n")
    }

    $clRaw = Get-Content $changelogPath -Raw
    $notesMd = ($noteItems | ForEach-Object { "- $_" }) -join "`r`n"
    $clSection = @"
## [$fullVer] - $today
### $Title
$notesMd

"@
    $clMarker = "`n## ["
    $idx = $clRaw.IndexOf($clMarker)
    if ($idx -ge 0) {
      $clRaw = $clRaw.Substring(0, $idx + 1) + $clSection + $clRaw.Substring($idx + 1)
      [System.IO.File]::WriteAllText($changelogPath, $clRaw)
    }
  }
  [System.IO.File]::WriteAllText($appVersionPath, $appVerRaw)
}

Write-Host "=== Genta Alarm Release Pipeline: v$fullVer ===" -ForegroundColor Cyan

if (-not $SkipTests) {
  flutter analyze
  if ($LASTEXITCODE -ne 0) { throw 'flutter analyze failed' }
  flutter test
  if ($LASTEXITCODE -ne 0) { throw 'flutter test failed' }
}

$releaseDir = Join-Path $Root "releases\v$fullVer"
if (-not $SkipApk) {
  . "$PSScriptRoot/shorebird-common.ps1"
  $ErrorActionPreference = 'Stop'
  $sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { "$env:LOCALAPPDATA/Android/Sdk" }
  $bt = Get-ChildItem "$sdk/build-tools" -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
  function Read-Apk($file) {
    $info = & "$($bt.FullName)/aapt.exe" dump badging $file
    if ($LASTEXITCODE -or ($info[0] -notmatch "^package: name='com\.alarm' versionCode='(\d+)' versionName='([^']+)'")) { throw "Invalid APK: $file" }
    $code = [int]$Matches[1]; $name = $Matches[2]
    $signature = & "$($bt.FullName)/apksigner.bat" verify --print-certs $file
    if ($LASTEXITCODE -or !(($signature -join "`n") -match 'Signer #1 certificate SHA-256 digest: ([0-9a-fA-F]+)')) { throw "Invalid signature: $file" }
    @{ code = $code; name = $name; cert = $Matches[1]; native = ($info -like 'native-code:*') }
  }
  New-Item -ItemType Directory -Force -Path $releaseDir | Out-Null
  $summaryLines = @("Genta Alarm v$fullVer", "https://alarm-cf82e.web.app")
  foreach ($abi in $androidTargets.Keys) {
    $target = $androidTargets[$abi]
    $code = $target.offset + $bld
    $dst = Join-Path $releaseDir "genta-alarm-v$fullVer-$abi.apk"
    $prevFile = Get-ChildItem "$Root/releases/*/genta-alarm-v*-$abi.apk" |
      Where-Object { $_.DirectoryName -ne $releaseDir -and $_.Directory.Name -match '\+(\d+)$' -and [int]$Matches[1] -lt $bld } |
      Sort-Object { [int]($_.Directory.Name.Split('+')[-1]) } -Descending | Select-Object -First 1
    if (!$prevFile) { throw "Missing previous APK for $abi" }
    $prev = Read-Apk $prevFile.FullName
    $candidate = $dst
    if (!(Test-Path $dst)) {
      $candidate = Join-Path $Root 'build/app/outputs/flutter-apk/app-release.apk'
      if (Test-Path $candidate) { Remove-Item -LiteralPath $candidate }
      & $shorebirdCmd release android --artifact apk --target-platform $target.platform --flutter-version 3.24.4 --build-number $code --no-confirm
      if ($LASTEXITCODE -ne 0) { throw "Shorebird release failed for $abi" }
    }
    $apk = Read-Apk $candidate
    if ($apk.cert -ne $prev.cert -or $apk.name -ne $semVer -or $apk.code -ne $code -or $code -le $prev.code -or $apk.native.Trim() -ne "native-code: '$abi'") {
      throw "APK incompatible with prior install: $abi"
    }
    if ($candidate -ne $dst) { Copy-Item -LiteralPath $candidate -Destination $dst }
    $summaryLines += "$abi : Shorebird $semVer+$code"
  }
  if ($Title.Trim().Length -gt 0) {
    $summaryLines += ""
    $summaryLines += "Release Title: $Title"
    foreach ($n in $Notes) { $summaryLines += "- $n" }
  }
  [System.IO.File]::WriteAllLines((Join-Path $releaseDir 'RELEASE_NOTES.txt'), $summaryLines)
}

if (-not $SkipWeb) {
  flutter build web --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build web failed' }
  npx --yes firebase-tools deploy --only hosting --project alarm-cf82e
  if ($LASTEXITCODE -ne 0) { throw 'Firebase hosting deploy failed' }
}

Write-Host "=== Selesai! Arsip rilis: $releaseDir ===" -ForegroundColor Green
if (Test-Path $releaseDir) {
  Get-ChildItem $releaseDir | Select-Object Name, @{Name='SizeMB';Expression={[math]::Round($_.Length/1MB,2)}}, LastWriteTime
}
