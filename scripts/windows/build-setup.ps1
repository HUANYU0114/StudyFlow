param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$archive = (Resolve-Path -LiteralPath $Bundle).Path
$destination = [IO.Path]::GetFullPath($Output)
if ([IO.Path]::GetExtension($destination) -ne '.exe') {
    throw 'Set Output to the Windows installer .exe path.'
}
$framework = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
$source = Join-Path $PSScriptRoot 'WindowsSetup.cs'
$hashFile = [IO.Path]::GetTempFileName()
try {
    Set-Content -LiteralPath $hashFile -Encoding ascii -NoNewline (Get-FileHash -LiteralPath $archive).Hash
    & $compiler /nologo /target:winexe /platform:x64 /codepage:65001 "/out:$destination" `
        /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll `
        /reference:System.IO.Compression.FileSystem.dll "/resource:$archive,StudyFlowBundle.zip" `
        "/resource:$hashFile,BundleHash.txt" $source
    if ($LASTEXITCODE) { throw 'Windows installer compilation failed.' }
} finally {
    Remove-Item -LiteralPath $hashFile -ErrorAction SilentlyContinue
}
