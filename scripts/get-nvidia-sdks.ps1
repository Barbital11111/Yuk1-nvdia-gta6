# Fetches the NVIDIA files DLSS and DLSS frame generation need (about 70 MB) from NVIDIA's own GitHub into
# nvidia-sdk\Streamline\bin\x64 here (git-ignored), where scripts\play-3070.ps1 looks for them. They are
# NVIDIA's, under NVIDIA's licences (saved beside them: read them); this repository does not and may not carry
# them, so each person gets them from NVIDIA directly. Run it once before scripts\play-3070.ps1 -DLSS.
# Nothing of NVIDIA's is needed to build the layer: the files are loaded when the game runs.
param(
    [ValidatePattern('^v[0-9]+(?:\.[0-9]+){2}(?:-[0-9A-Za-z.-]+)?$')]
    [string]$StreamlineTag = 'v2.14.16',
    # Another folder for them than nvidia-sdk here (`victory get-dlss` names one under %LOCALAPPDATA%\victory).
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest's progress bar makes it many times slower
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$sdk = if ($To) { $To } else { Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'nvidia-sdk' }
$provider = $null
$drive = $null
$sdk = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($sdk, [ref]$provider, [ref]$drive)
if ($provider.Name -ne 'FileSystem') { throw 'The SDK destination must be a filesystem path.' }
$sl = Join-Path $sdk 'Streamline'
# What is loaded when the game runs: Streamline's interposer and plugins, DLSS and the frame generation model.
$dlls = 'sl.interposer.dll', 'sl.common.dll', 'sl.dlss.dll', 'sl.dlss_g.dll', 'sl.reflex.dll', 'sl.pcl.dll', 'nvngx_dlss.dll', 'nvngx_dlssg.dll'

# One file from a URL, with curl's progress line where Windows has curl (it has since Windows 10 1803).
function Get-File([string]$Url, [string]$To) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($To))
    $part = "$To.part"
    $curl = Join-Path ([Environment]::SystemDirectory) 'curl.exe'
    if ([IO.File]::Exists($curl)) {
        & $curl --location --fail --silent --show-error --progress-bar --output $part $Url
        if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $part -ErrorAction SilentlyContinue; throw "could not get $Url" }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $part -UseBasicParsing -ErrorAction Stop
    }
    [IO.File]::Move($part, $To)
}

# Keep remote entry names out of filesystem paths. The output is either a
# fixed DLL name or a plain license filename. Exclude development builds.
function Get-SdkRelativePath([string]$Name) {
    if ($Name -match '(?:^|/)(?:development|\.|\.\.)(?:/|$)') { return }
    if ($Name -match '^(?:[A-Za-z0-9_.-]+/)*bin/x64/([A-Za-z0-9_.-]+)$') {
        $leaf = $Matches[1]
        if ($leaf -match '^(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)') { return }
        if ($dlls -contains $leaf -or $leaf -match '^[A-Za-z0-9_.-]*license[A-Za-z0-9_.-]*\.txt$') {
            return "bin\x64\$leaf"
        }
    }
    if ($Name -match '^(?:[A-Za-z0-9_.-]+/)?license\.txt$') { return 'license.txt' }
}

function Assert-SdkEntrySize([string]$Relative, [long]$Size) {
    $max = if ($Relative.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)) { 128MB } else { 1MB }
    if ($Size -le 0 -or $Size -gt $max) { throw "Invalid size for $Relative ($Size bytes)." }
}

# The expected length is already bounded by the caller. Reject short or
# oversized responses without copying arbitrary amounts of data.
function Copy-Exact([IO.Stream]$Source, [IO.Stream]$Destination, [long]$Length) {
    $buffer = [byte[]]::new(64KB)
    while ($Length -gt 0) {
        $read = $Source.Read($buffer, 0, [int][Math]::Min($buffer.Length, $Length))
        if ($read -eq 0) { throw 'Short archive response or entry.' }
        $Destination.Write($buffer, 0, $read)
        $Length -= $read
    }
    if ($Source.ReadByte() -ne -1) { throw 'Archive response or entry exceeds its declared size.' }
}

# Bytes first..last of a URL.
function Get-Range([string]$Url, [long]$First, [long]$Last) {
    $q = [Net.HttpWebRequest]::Create($Url)
    $q.UserAgent = 'get-nvidia-sdks'
    $q.AddRange($First, $Last)
    $r = $q.GetResponse()
    try {
        if ([int]$r.StatusCode -ne 206) { throw 'the server does not give parts of the file' }
        $m = New-Object IO.MemoryStream
        try {
            Copy-Exact ($r.GetResponseStream()) $m ($Last - $First + 1)
            , $m.ToArray()
        } finally { $m.Dispose() }
    } finally { $r.Close() }
}

# Takes the named files out of a zip on a server without downloading the whole zip: its directory is at
# its end, and each file in it can be asked for by its place.
function Get-FromZip([string]$Url, [string]$Into) {
    # Where the file really is (the download address redirects), and how long it is.
    $h = [Net.HttpWebRequest]::Create($Url); $h.Method = 'HEAD'; $h.UserAgent = 'get-nvidia-sdks'
    $r = $h.GetResponse(); $real = $r.ResponseUri.AbsoluteUri; $length = $r.ContentLength; $r.Close()
    if ($length -lt 22) { throw 'No valid archive length.' }
    $tailLen = [Math]::Min($length, 2MB)
    $tail = Get-Range $real ($length - $tailLen) ($length - 1)
    $end = -1
    for ($i = $tail.Length - 22; $i -ge 0; $i--) {
        if ($tail[$i] -eq 0x50 -and $tail[$i + 1] -eq 0x4b -and $tail[$i + 2] -eq 5 -and $tail[$i + 3] -eq 6) { $end = $i; break }
    }
    if ($end -lt 0) { throw 'no zip directory found' }
    $dirSize = [BitConverter]::ToUInt32($tail, $end + 12)
    $dirAt = [BitConverter]::ToUInt32($tail, $end + 16)
    if ($dirSize -lt 46 -or $dirSize -gt 16MB -or ([long]$dirAt + $dirSize) -gt $length) {
        throw 'Invalid archive directory.'
    }
    $dir = if ($dirAt -ge $length - $tailLen) {
        $from = [int]($dirAt - ($length - $tailLen)); , $tail[$from..($from + $dirSize - 1)]
    } else { Get-Range $real $dirAt ($dirAt + $dirSize - 1) }
    $got = 0
    $at = 0
    while ($at + 46 -le $dir.Length -and [BitConverter]::ToUInt32($dir, $at) -eq 0x02014b50) {
        $method = [BitConverter]::ToUInt16($dir, $at + 10)
        $packed = [BitConverter]::ToUInt32($dir, $at + 20)
        $size = [BitConverter]::ToUInt32($dir, $at + 24)
        $nameLen = [BitConverter]::ToUInt16($dir, $at + 28)
        $extraLen = [BitConverter]::ToUInt16($dir, $at + 30)
        $noteLen = [BitConverter]::ToUInt16($dir, $at + 32)
        $headerAt = [BitConverter]::ToUInt32($dir, $at + 42)
        $name = [Text.Encoding]::UTF8.GetString($dir, $at + 46, $nameLen)
        $at += 46 + $nameLen + $extraLen + $noteLen
        $rel = Get-SdkRelativePath $name
        if (-not $rel) { continue }
        Assert-SdkEntrySize $rel $size
        if ($packed -le 0 -or $packed -gt 129MB -or ([long]$headerAt + 30 + $packed) -gt $length) {
            throw "Invalid packed size for $rel."
        }
        $to = Join-Path $Into $rel
        if (Test-Path -LiteralPath $to) {
            if ($rel.EndsWith('.txt', [StringComparison]::OrdinalIgnoreCase)) { continue }
            throw "Duplicate archive entry for $rel."
        }
        # The file's own header (its extra field may be longer than the directory's), then its bytes.
        $last = [Math]::Min($length - 1, [long]$headerAt + 30 + $nameLen + 2048 + $packed - 1)
        $piece = Get-Range $real $headerAt $last
        if ([BitConverter]::ToUInt32($piece, 0) -ne 0x04034b50) { throw "no file header for $name" }
        $dataAt = 30 + [BitConverter]::ToUInt16($piece, 26) + [BitConverter]::ToUInt16($piece, 28)
        if ($dataAt + $packed -gt $piece.Length) { throw "the header of $name is longer than expected" }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
        $output = [IO.File]::Open($to, 'CreateNew', 'Write', 'None')
        try {
            if ($method -eq 0 -and $packed -eq $size) {
                $output.Write($piece, $dataAt, [int]$packed)
            } elseif ($method -eq 8) {
                $entryStream = [IO.MemoryStream]::new($piece, $dataAt, [int]$packed)
                $z = [IO.Compression.DeflateStream]::new($entryStream, [IO.Compression.CompressionMode]::Decompress)
                try { Copy-Exact $z $output $size } finally { $z.Dispose(); $entryStream.Dispose() }
            } else { throw "Invalid compression for $rel." }
        } finally { $output.Dispose() }
        Write-Host ("  {0}  {1:N1} MB" -f $rel, ($size / 1MB))
        $got++
    }
    $got
}

# The full archive uses the same allowlist and writes only its named entries
# to staging. No archive API is handed an unchecked output path.
function Expand-Sdk([string]$Path, [string]$Into) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $zip.Entries) {
            $rel = Get-SdkRelativePath $entry.FullName
            if (-not $rel) { continue }
            Assert-SdkEntrySize $rel $entry.Length
            $to = Join-Path $Into $rel
            if (Test-Path -LiteralPath $to) {
                if ($rel.EndsWith('.txt', [StringComparison]::OrdinalIgnoreCase)) { continue }
                throw "Duplicate archive entry for $rel."
            }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
            $output = [IO.File]::Open($to, 'CreateNew', 'Write', 'None')
            try {
                $entryStream = $entry.Open()
                try { Copy-Exact $entryStream $output $entry.Length } finally { $entryStream.Dispose() }
            } finally { $output.Dispose() }
        }
    } finally { $zip.Dispose() }
}

function Assert-NvidiaSigned([string]$Directory) {
    foreach ($part in @($Directory, (Join-Path $Directory 'bin'), (Join-Path $Directory 'bin\x64'))) {
        $item = Get-Item -LiteralPath $part
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "SDK directory is not a plain directory: $part"
        }
    }
    $bin = Join-Path $Directory 'bin\x64'
    foreach ($entry in (Get-ChildItem -LiteralPath $bin -File -Force -Filter '*.dll')) {
        if ($entry.Name -notin $dlls) { throw "Unexpected SDK DLL: $($entry.Name)" }
    }
    foreach ($name in $dlls) {
        $file = Join-Path $bin $name
        $item = Get-Item -LiteralPath $file
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "SDK DLL is not a plain file: $name"
        }
        Assert-SdkEntrySize $name $item.Length
        $sig = Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $file
        $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.GetNameInfo('SimpleName', $false) } else { '' }
        if ($sig.Status -ne 'Valid' -or $signer -cne 'NVIDIA Corporation') {
            throw "NVIDIA signature required for $name (status $($sig.Status), signer '$signer')."
        }
    }
}

Write-Host "NVIDIA Streamline $StreamlineTag with DLSS and frame generation, from github.com/NVIDIA-RTX/Streamline (about 70 MB):"
if (Test-Path -LiteralPath $sl) {
    try { Assert-NvidiaSigned $sl }
    catch { throw "Existing SDK directory was left untouched. Move it aside or choose an empty -To directory. $($_.Exception.Message)" }
    Write-Host '  existing SDK DLLs verified, signed by NVIDIA'
} else {
    [void][IO.Directory]::CreateDirectory($sdk)
    $stage = Join-Path $sdk ('.streamline-download-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        $url = "https://github.com/NVIDIA-RTX/Streamline/releases/download/$StreamlineTag/streamline-sdk-$StreamlineTag.zip"
        $ready = Join-Path $stage 'ranged'
        try {
            [void](Get-FromZip $url $ready)
            Assert-NvidiaSigned $ready
        } catch {
            Write-Host "  Range download did not produce a verified SDK ($($_.Exception.Message)). Trying the full archive."
            $zip = Join-Path $stage 'streamline.zip'
            Get-File $url $zip
            $ready = Join-Path $stage 'full'
            Expand-Sdk $zip $ready
            Assert-NvidiaSigned $ready
        }
        # The staging directory shares the destination's volume. A racing
        # install wins without being overwritten. The final path sees one
        # complete directory only after every DLL passes.
        [IO.Directory]::Move($ready, $sl)
    } finally {
        $item = Get-Item -LiteralPath $stage -ErrorAction SilentlyContinue
        if ($item -and $item.FullName -eq $stage -and $item.Parent.FullName.TrimEnd('\') -eq $sdk.TrimEnd('\') -and
            -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host '  installed SDK DLLs verified, signed by NVIDIA'
}
Write-Host "  licences: $(Join-Path $sl 'license.txt') (Streamline) and the *.license.txt files in $(Join-Path $sl 'bin\x64') (DLSS, Reflex)"
Write-Host ''
Write-Host 'Done. They are used from the next start.'
