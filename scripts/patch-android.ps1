param(
  [Parameter(Mandatory)][string]$Notes,
  [ValidateSet('arm64-v8a','armeabi-v7a','x86_64')][string[]]$Abi = @('arm64-v8a','armeabi-v7a','x86_64')
)
Set-Location (Split-Path -Parent $PSScriptRoot)
. "$PSScriptRoot/shorebird-common.ps1"
$version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$')
if (!$version.Success -or !$Notes.Trim()) { throw 'Expected release version and patch notes.' }
$sem = $version.Groups[1].Value
$build = [int]$version.Groups[2].Value
$archive = "releases/v$sem+$build"
foreach ($arch in $Abi) {
  if (!(Test-Path "$archive/genta-alarm-v$sem+$build-$arch.apk")) { throw "Missing base APK for $arch" }
}
flutter analyze
if ($LASTEXITCODE) { throw 'Analysis failed' }
flutter test
if ($LASTEXITCODE) { throw 'Tests failed' }
foreach ($arch in $Abi) {
  $base = "$sem+" + ($androidTargets[$arch].offset + $build)
  $json = & $shorebirdCmd patch android --release-version $base --track staging --no-confirm --json
  if ($LASTEXITCODE) { throw "Patch failed for $arch. Retry only pending ABIs with -Abi." }
  $result = ($json -join "`n") | ConvertFrom-Json
  $patch = @($result.data.patches | Where-Object { $_.release_version -eq $base -and $_.platform -eq 'android' })
  if ($patch.Count -ne 1 -or !$patch[0].patch_number) { throw "Check Shorebird Console before retrying $base." }
  $number = $patch[0].patch_number
  Add-Content -Encoding UTF8 "$archive/PATCHES.md" "- $(Get-Date -Format yyyy-MM-dd) | $arch | $base | staging #$number | $Notes" -ErrorAction Stop
  Write-Host "Test: shorebird preview --release-version $base --track staging"
  Write-Host "Promote: shorebird patches promote --release-version $base --patch-number $number"
  Write-Host "Rollback: shorebird patches rollback --release-version $base --patch-number $number"
}
