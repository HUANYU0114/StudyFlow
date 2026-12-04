param(
    [Parameter(Mandatory)]
    [string]$FlutterSdk
)

$ErrorActionPreference = 'Stop'
$sdk = (Resolve-Path -LiteralPath $FlutterSdk).Path
$android = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../app/android')).Path
$wrapper = Join-Path $sdk 'bin/cache/artifacts/gradle_wrapper'
foreach ($name in 'gradlew', 'gradlew.bat', 'gradle/wrapper/gradle-wrapper.jar') {
    if (!(Test-Path -LiteralPath (Join-Path $wrapper $name) -PathType Leaf)) {
        throw 'The Flutter Android cache is incomplete. Run flutter precache --android with the pinned Flutter SDK.'
    }
}
foreach ($name in 'gradlew', 'gradlew.bat') {
    Copy-Item -LiteralPath (Join-Path $wrapper $name) -Destination $android -Force
}
Copy-Item -LiteralPath (Join-Path $wrapper 'gradle/wrapper/gradle-wrapper.jar') -Destination (Join-Path $android 'gradle/wrapper') -Force
