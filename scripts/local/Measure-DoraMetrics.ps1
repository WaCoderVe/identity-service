<#
.SYNOPSIS
    Berechnet die vier DORA-Kennzahlen fuer Staging.

.DESCRIPTION
    Liest eine Kopie des Ereignisprotokolls vom Server (events.jsonl, Format
    in scripts/server/lib/deploy-events.sh, E-5-215) und die lokale git-Historie.
    Das Skript aendert nichts und braucht kein Netz.

    Kennzahlen:
      Deployment Frequency  verschiedene Freigaben mit "deployed" je Woche,
                            vom ersten Ereignis bis AsOf
      Lead Time             Median vom Merge einer Aenderung bis zum Deploy,
                            der sie auf Staging bringt
      Change Failure Rate   Freigaben mit "rolled_back" oder "failed",
                            geteilt durch alle versuchten Freigaben
      Recovery Time         Median vom Beginn einer Stoerung ("unhealthy",
                            "failed") bis wieder ein gesunder Stand laeuft
                            ("recovered", "deployed", "rolled_back")

    Lead Time im Detail: Nicht jeder Commit zwischen zwei Deploys ist auf
    Staging angekommen.
      - Image-Eingaben kommen erst mit der Freigabe an, die einen neuen
        Digest fuer genau dieses Image in deploy/staging.json nennt. Der
        Commit, der den Digest eintraegt, kann nicht selbst in dem Image
        stecken; er zaehlt zum naechsten. Ein alter Digest (Umbenennung,
        Rueckkehr zu einem frueheren Image) liefert nichts Neues.
        Betrifft ein Commit mehrere Images, zaehlt das erste.
      - Konfiguration steckt im Freigabe-Bundle und kommt mit dem naechsten
        Deploy an. Aendert ein Commit beides, gilt der spaetere Zeitpunkt.
      - Alles andere (Doku, Tests, CI, Server-Skripte) liefert der Deploy
        nicht aus und zaehlt nicht.
    Grenze: Ein Commit, der nach dem Bau des Images, aber vor der Freigabe
    gemergt wurde, wird etwas zu frueh zugeordnet.

    Wenig Daten: Jede Zahl steht mit ihrer Anzahl da. Unter fuenf Werten
    kommt ein Hinweis, ohne Werte "keine Daten", nie eine 0.

    Fail closed: Eine unlesbare Zeile oder ein unbekannter Commit bricht ab.
    Sonst saehe ein kaputtes Protokoll nach guten Zahlen aus.

    Exit-Codes:
      0  Bericht ausgegeben
      2  Voraussetzung fehlt (git, Repository, Protokoll) oder GIT_DIR und
         aehnliche Variablen lenken git auf ein anderes Repository
      3  Protokoll leer oder ungueltig
      4  git-Historie passt nicht zum Protokoll

.PARAMETER EventsPath
    Pfad zur Kopie von events.jsonl.

.PARAMETER RepositoryPath
    Arbeitsverzeichnis des Repositorys. Standard: das Repository, in dem
    dieses Skript liegt.

.PARAMETER AsOf
    Ende des Zeitraums. Standard: jetzt.

.PARAMETER AsJson
    Gibt die Werte als JSON aus, fuer Tests und spaetere Auswertungen.

.EXAMPLE
    .\scripts\local\Measure-DoraMetrics.ps1 -EventsPath "$HOME\Downloads\events.jsonl"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $EventsPath,
    [string] $RepositoryPath = '',
    [DateTimeOffset] $AsOf = [DateTimeOffset]::UtcNow,
    [switch] $AsJson
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Ab so vielen Werten gilt eine Kennzahl als belastbar genug ohne Hinweis.
$MinimumSampleSize = 5

$ReleaseFile = 'deploy/staging.json'

# Eingaben je Image; Schluessel wie in deploy/staging.json.
$ImagePaths = [ordered]@{
    api   = @(
        'src', 'Dockerfile', '.dockerignore', 'Directory.Build.props',
        'Directory.Packages.props', 'nuget.config', 'global.json', '.editorconfig')
    nginx = @('docker/nginx')
    lego  = @('docker/lego')
}
$AllImagePaths = @($ImagePaths.Values | ForEach-Object { $_ })
# Uebrige Dateien des Freigabe-Bundles (RELEASE_FILES in
# scripts/server/lib/release-rules.sh; Test-DoraMetrics.ps1 prueft den Gleichstand).
$ConfigPaths = @('compose.yaml', 'compose.staging.yaml', 'nginx.staging.conf', 'nginx/snippets')

function Stop-Measurement {
    param([int] $Code, [string] $Message)
    [Console]::Error.WriteLine("FEHLER (Exit $Code): $Message")
    exit $Code
}

# Ruft git auf und gibt die Zeilen von stdout zurueck. Nur der Exit-Code
# entscheidet. ErrorActionPreference gilt nur in dieser Funktion: PowerShell
# 5.1 macht aus stderr nativer Programme sonst einen Abbruch.
function Invoke-Git {
    param([string[]] $Arguments, [int[]] $AllowedExitCodes = @(0))
    $ErrorActionPreference = 'Continue'
    $output = @(& git -C $script:repository @Arguments 2>$null)
    $script:gitExitCode = $LASTEXITCODE
    if ($AllowedExitCodes -notcontains $script:gitExitCode) {
        Stop-Measurement 4 "git $($Arguments[0]) gescheitert (Exit $script:gitExitCode)."
    }
    return $output
}

function Get-Median {
    param([double[]] $Values)
    if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
    $sorted = @($Values | Sort-Object)
    $middle = [int][Math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 1) { return $sorted[$middle] }
    return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}

function Format-Number {
    param([double] $Value)
    return $Value.ToString('0.#', [Globalization.CultureInfo]::GetCultureInfo('de-DE'))
}

function Format-Duration {
    param([double] $Minutes)
    if ($Minutes -lt 60) { return "$(Format-Number $Minutes) min" }
    if ($Minutes -lt 2880) { return "$(Format-Number ($Minutes / 60)) h" }
    return "$(Format-Number ($Minutes / 1440)) Tage"
}

function Get-SampleNote {
    param([int] $Count)
    if ($Count -lt $MinimumSampleSize) { return ' - zu wenig Daten' }
    return ''
}

# --- Voraussetzungen ----------------------------------------------------------
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Stop-Measurement 2 'git wurde nicht gefunden.' }
# Diese Variablen haben Vorrang vor "git -C": Die Zahlen kaemen aus einem
# anderen Repository. git setzt sie zum Beispiel in Hooks.
foreach ($name in @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_OBJECT_DIRECTORY', 'GIT_NAMESPACE')) {
    if ([Environment]::GetEnvironmentVariable($name)) { Stop-Measurement 2 "Umgebungsvariable $name ist gesetzt." }
}
if ($RepositoryPath -eq '') { $RepositoryPath = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
if (-not (Test-Path -LiteralPath $RepositoryPath -PathType Container)) {
    Stop-Measurement 2 "Repository nicht gefunden: $RepositoryPath"
}
$repository = (Resolve-Path -LiteralPath $RepositoryPath).ProviderPath
$shallow = @(Invoke-Git @('rev-parse', '--is-shallow-repository') -AllowedExitCodes @(0, 128))
if ($gitExitCode -ne 0) { Stop-Measurement 2 "Kein git-Repository: $repository" }
# Pfade gelten in git relativ zum Ordner des Aufrufs: immer von der Wurzel aus,
# sonst faende "git log" nichts und die Lead Time hiesse "keine Daten".
$up = @(Invoke-Git @('rev-parse', '--show-cdup'))
if ($up.Count -gt 0 -and $up[0] -ne '') {
    $repository = (Resolve-Path -LiteralPath (Join-Path $repository $up[0])).ProviderPath
}
if ($shallow[0] -ne 'false') { Stop-Measurement 4 'Die git-Historie ist unvollstaendig (shallow clone).' }
if (-not (Test-Path -LiteralPath $EventsPath -PathType Leaf)) {
    Stop-Measurement 2 "Protokoll nicht gefunden: $EventsPath"
}

# --- Protokoll lesen ------------------------------------------------------------
# Strenge Form statt ConvertFrom-Json: Ein fehlendes oder fremdes Feld faellt
# sofort auf, und beide PowerShell-Versionen lesen die Zeit gleich.
$pattern = '^\{"v":1,"time":"([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)",' +
    '"event":"(deployed|rolled_back|failed|unhealthy|recovered)","run":"([1-9][0-9]{0,17})",' +
    '"commit":"([0-9a-f]{40})","previous":(?:null|"([0-9a-f]{40})"),"exit":[0-9]{1,3}\}$'
$events = New-Object System.Collections.Generic.List[object]
$lineNumber = 0
foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $EventsPath).ProviderPath)) {
    $lineNumber++
    $match = [regex]::Match($line, $pattern)
    if (-not $match.Success) { Stop-Measurement 3 "Zeile $lineNumber im Protokoll ist ungueltig." }
    $time = [DateTimeOffset]::MinValue
    $parsed = [DateTimeOffset]::TryParseExact(
        $match.Groups[1].Value, "yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal, [ref] $time)
    if (-not $parsed) { Stop-Measurement 3 "Zeile $lineNumber im Protokoll hat keine gueltige Zeit." }
    if ($events.Count -gt 0 -and $time -lt $events[$events.Count - 1].Time) {
        Stop-Measurement 3 "Zeile $lineNumber im Protokoll ist aelter als die Zeile davor."
    }
    $events.Add([pscustomobject]@{
            Time     = $time
            Event    = $match.Groups[2].Value
            Run      = $match.Groups[3].Value
            Commit   = $match.Groups[4].Value
            Previous = $match.Groups[5].Value
        })
}
# Der Server legt die Datei erst mit dem ersten Ereignis an. Leer heisst also:
# Die Kopie ist misslungen, nicht "es gab nichts".
if ($events.Count -eq 0) { Stop-Measurement 3 'Das Protokoll ist leer.' }
if ($AsOf -lt $events[$events.Count - 1].Time) {
    Stop-Measurement 3 'Das letzte Ereignis liegt nach dem Ende des Zeitraums (AsOf).'
}

# --- Deployment Frequency und Change Failure Rate --------------------------------
# Gezaehlt werden Freigaben (Run-IDs), nicht Versuche: Der Timer wiederholt
# eine kaputte Freigabe alle fuenf Minuten.
$deployed = New-Object System.Collections.Generic.List[object]
$deployedRuns = @{}
$attemptedRuns = @{}
$failedRuns = @{}
foreach ($entry in $events) {
    switch ($entry.Event) {
        'deployed' {
            $attemptedRuns[$entry.Run] = $true
            if (-not $deployedRuns.ContainsKey($entry.Run)) {
                $deployedRuns[$entry.Run] = $true
                $deployed.Add($entry)
            }
        }
        { $_ -eq 'rolled_back' -or $_ -eq 'failed' } {
            $attemptedRuns[$entry.Run] = $true
            $failedRuns[$entry.Run] = $true
        }
    }
}
$periodDays = ($AsOf - $events[0].Time).TotalDays
$deploymentsPerWeek = $null
# Unter einer Woche waere "je Woche" eine Hochrechnung, keine Messung.
if ($periodDays -ge 7) { $deploymentsPerWeek = $deployed.Count / ($periodDays / 7) }
$failureRate = $null
if ($attemptedRuns.Count -gt 0) { $failureRate = 100.0 * $failedRuns.Count / $attemptedRuns.Count }

# --- Recovery Time ---------------------------------------------------------------
$outages = New-Object System.Collections.Generic.List[double]
$outageStart = $null
foreach ($entry in $events) {
    if ($entry.Event -eq 'unhealthy' -or $entry.Event -eq 'failed') {
        if ($null -eq $outageStart) { $outageStart = $entry.Time }
    }
    elseif ($null -ne $outageStart) {
        # rolled_back beendet eine Stoerung auch: Der alte Stand laeuft gesund.
        $outages.Add(($entry.Time - $outageStart).TotalMinutes)
        $outageStart = $null
    }
}
$openOutageMinutes = $null
if ($null -ne $outageStart) { $openOutageMinutes = ($AsOf - $outageStart).TotalMinutes }

# --- Lead Time -------------------------------------------------------------------
# Commits im Bereich, die einen der Pfade aendern: SHA -> Zeit des Merges.
function Get-ChangeTimes {
    param([string[]] $Range, [string[]] $Paths)
    $result = @{}
    foreach ($row in @(Invoke-Git (@('log', '--no-show-signature', '--format=%H %ct') + $Range + @('--') + $Paths))) {
        if ($row -notmatch '^[0-9a-f]{40} [0-9]+$') { Stop-Measurement 4 'Unerwartete Ausgabe von git log.' }
        $sha, $seconds = $row -split ' '
        $result[$sha] = [DateTimeOffset]::FromUnixTimeSeconds([long] $seconds)
    }
    return $result
}

# Digest eines Images laut deploy/staging.json im Commit; '' ohne Datei.
$digestCache = @{}
function Get-ImageDigest {
    param([string] $Commit, [string] $Image)
    $key = "$Commit $Image"
    if (-not $digestCache.ContainsKey($key)) {
        $digest = ''
        $content = @(Invoke-Git @('show', "${Commit}:$ReleaseFile") -AllowedExitCodes @(0, 128))
        if ($gitExitCode -eq 0) {
            $found = [regex]::Matches(($content -join "`n"), '"' + $Image + '": "[^"]+@(sha256:[0-9a-f]{64})"')
            if ($found.Count -ne 1) { Stop-Measurement 4 "$ReleaseFile in $Commit nennt keinen Digest fuer $Image." }
            $digest = $found[0].Groups[1].Value
        }
        $digestCache[$key] = $digest
    }
    return $digestCache[$key]
}

# Der Commit, der den Digest zum ersten Mal in die Freigabe eingetragen hat.
# Bewusst der erste: Kehrt eine Freigabe zu einem alten Image zurueck, zaehlt
# dessen urspruenglicher Stand.
function Get-DigestOrigin {
    param([string[]] $Releases, [string] $Image, [string] $Digest)
    foreach ($release in $Releases) {
        if ((Get-ImageDigest $release $Image) -eq $Digest) { return $release }
    }
    Stop-Measurement 4 "Herkunft des Digests fuer $Image nicht gefunden."
}

function Assert-Commit {
    param([string] $Commit)
    Invoke-Git @('cat-file', '-e', $Commit) -AllowedExitCodes @(0, 1, 128) | Out-Null
    if ($gitExitCode -ne 0) {
        Stop-Measurement 4 "Commit $Commit fehlt lokal. Zuerst 'git fetch origin' ausfuehren."
    }
}

$leadTimes = New-Object System.Collections.Generic.List[double]
$counted = @{}
$base = ''
foreach ($deploy in $deployed) {
    Assert-Commit $deploy.Commit
    # Der Server nennt den Vorgaenger selbst; nur ohne Angabe gilt der letzte
    # protokollierte Deploy. Ganz ohne Vorgaenger fehlt der Vergleich.
    if ($deploy.Previous -ne '') { $base = $deploy.Previous }
    if ($base -ne '' -and $base -ne $deploy.Commit) {
        Assert-Commit $base
        Invoke-Git @('merge-base', '--is-ancestor', $base, $deploy.Commit) -AllowedExitCodes @(0, 1) | Out-Null
        if ($gitExitCode -ne 0) {
            Stop-Measurement 4 "Commit $base ist kein Vorgaenger von $($deploy.Commit)."
        }

        $range = @("$base..$($deploy.Commit)")
        $arrived = Get-ChangeTimes $range $ConfigPaths
        # Aendert ein Commit auch ein Image, kommt er erst mit diesem an.
        foreach ($sha in @((Get-ChangeTimes $range $AllImagePaths).Keys)) { $arrived.Remove($sha) }

        # Alle Commits, die die Freigabe geaendert haben, der aelteste zuerst.
        $releases = @(Invoke-Git @('log', '--no-show-signature', '--reverse', '--format=%H', $deploy.Commit, '--', $ReleaseFile))
        foreach ($image in $ImagePaths.Keys) {
            $newDigest = Get-ImageDigest $deploy.Commit $image
            $oldDigest = Get-ImageDigest $base $image
            if ($newDigest -eq '' -or $newDigest -eq $oldDigest) { continue }
            $newOrigin = Get-DigestOrigin $releases $image $newDigest
            $oldOrigin = ''
            if ($oldDigest -ne '') {
                $oldOrigin = Get-DigestOrigin $releases $image $oldDigest
                # Rueckkehr zu einem aelteren Image: nichts Neues.
                if ([array]::IndexOf($releases, $newOrigin) -lt [array]::IndexOf($releases, $oldOrigin)) { continue }
            }
            # Von der alten Eintragung (einschliesslich) bis vor die neue.
            $changes = Get-ChangeTimes @($newOrigin) $ImagePaths[$image]
            $changes.Remove($newOrigin)
            if ($oldOrigin -ne '') {
                foreach ($sha in @((Get-ChangeTimes @($oldOrigin) $ImagePaths[$image]).Keys)) {
                    if ($sha -ne $oldOrigin) { $changes.Remove($sha) }
                }
            }
            foreach ($sha in @($changes.Keys)) { $arrived[$sha] = $changes[$sha] }
        }

        foreach ($sha in @($arrived.Keys)) {
            if ($counted.ContainsKey($sha)) { continue }
            $counted[$sha] = $true
            $minutes = ($deploy.Time - $arrived[$sha]).TotalMinutes
            if ($minutes -lt 0) { Stop-Measurement 4 "Commit $sha ist juenger als sein Deploy." }
            $leadTimes.Add($minutes)
        }
    }
    $base = $deploy.Commit
}

# --- Ausgabe ---------------------------------------------------------------------
$leadMedian = Get-Median $leadTimes.ToArray()
$recoveryMedian = Get-Median $outages.ToArray()
$longestOutage = $null
if ($outages.Count -gt 0) { $longestOutage = ($outages | Measure-Object -Maximum).Maximum }

if ($AsJson) {
    [pscustomobject]@{
        periodDays           = $periodDays
        deployments          = $deployed.Count
        deploymentsPerWeek   = $deploymentsPerWeek
        leadTimeCount        = $leadTimes.Count
        leadTimeMedian       = $leadMedian
        attemptedReleases    = $attemptedRuns.Count
        failedReleases       = $failedRuns.Count
        changeFailureRate    = $failureRate
        outageCount          = $outages.Count
        recoveryTimeMedian   = $recoveryMedian
        longestOutage        = $longestOutage
        openOutageMinutes    = $openOutageMinutes
        minimumSampleSize    = $MinimumSampleSize
    } | ConvertTo-Json
    exit 0
}

$from = $events[0].Time.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
$to = $AsOf.ToUniversalTime().ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
Write-Output "DORA-Kennzahlen fuer Staging, $from bis $to (UTC)"
Write-Output ''

$text = 'keine Daten'
if ($deployed.Count -gt 0) {
    $text = "$($deployed.Count) Deploys"
    if ($null -ne $deploymentsPerWeek) {
        $text = "$(Format-Number $deploymentsPerWeek) je Woche ($text)$(Get-SampleNote $deployed.Count)"
    }
    else { $text += ' - Zeitraum unter einer Woche, zu wenig Daten' }
}
Write-Output "Deployment Frequency  $text"

$text = 'keine Daten'
if ($leadTimes.Count -gt 0) {
    $text = "$(Format-Duration $leadMedian) (Median aus $($leadTimes.Count) Aenderungen)$(Get-SampleNote $leadTimes.Count)"
}
Write-Output "Lead Time             $text"

$text = 'keine Daten'
if ($null -ne $failureRate) {
    $text = "$(Format-Number $failureRate) % ($($failedRuns.Count) von $($attemptedRuns.Count) Freigaben)$(Get-SampleNote $attemptedRuns.Count)"
}
Write-Output "Change Failure Rate   $text"

$text = 'keine Daten'
if ($outages.Count -gt 0) {
    $text = "$(Format-Duration $recoveryMedian) (Median aus $($outages.Count) Stoerungen, laengste $(Format-Duration $longestOutage))$(Get-SampleNote $outages.Count)"
}
Write-Output "Recovery Time         $text"
if ($null -ne $openOutageMinutes) {
    Write-Output "ACHTUNG: Eine Stoerung dauert an, bisher $(Format-Duration $openOutageMinutes)."
}
exit 0
