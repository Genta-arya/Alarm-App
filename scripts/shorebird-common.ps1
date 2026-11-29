$shorebirdCmd = (Get-Command shorebird -ErrorAction SilentlyContinue).Source
if (!$shorebirdCmd) { $shorebirdCmd = Join-Path $env:USERPROFILE '.shorebird/bin/shorebird.bat' }
if (!(Test-Path $shorebirdCmd)) { throw 'Install the Shorebird CLI first.' }
if (!(Test-Path (Join-Path $PSScriptRoot '../shorebird.yaml'))) { throw 'Link the project with shorebird init before releasing.' }

# Match versionCode offsets from the previously distributed Flutter split APKs.
$androidTargets = [ordered]@{
  'arm64-v8a' = @{ platform = 'android-arm64'; offset = 2000 }
  'armeabi-v7a' = @{ platform = 'android-arm'; offset = 1000 }
  'x86_64' = @{ platform = 'android-x64'; offset = 4000 }
}
