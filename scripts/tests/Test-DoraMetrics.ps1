<#
.SYNOPSIS
    Faelle fuer scripts/local/Measure-DoraMetrics.ps1.

.DESCRIPTION
    Baut in einem temporaeren Ordner ein kleines git-Repository mit bekannten
    Zeiten und dazu passende Protokolle. Jede erwartete Zahl ist von Hand
    ausgerechnet. Jeder Fehlerfall verlangt Exit-Code UND Grund (E-5-114).

    Das Repository entsteht mit "git fast-import": feste Zeiten, ein Aufruf,
    unabhaengig von der git-Konfiguration des Rechners.

    Exit-Codes:
      0  alle Faelle wie erwartet
      3  mindestens ein Fall weicht ab

.EXAMPLE
    .\scripts\tests\Test-DoraMetrics.ps1
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$subject = Join-Path $PSScriptRoot '../local/Measure-DoraMetrics.ps1'
$engine = (Get-Process -Id $PID).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ('dora-' + [guid]::NewGuid().ToString('N'))
$repo = Join-Path $work 'repo'
$eventsFile = Join-Path $work 'events.jsonl'
$start = [DateTimeOffset]::Parse('2026-01-05T00:00:00Z', [Globalization.CultureInfo]::InvariantCulture)
$failures = 0

function Write-Result {
    param([string] $Label, [bool] $Ok, [string] $Detail = '')
    if ($Ok) { Write-Output "ok   $Label" }
    else {
        Write-Output "FEHLER ${Label}: $Detail"
        $script:failures++
    }
}

function Invoke-Native {
    param([string] $File, [string[]] $Arguments, [string] $InputText = '', [hashtable] $Environment = @{})
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $File
    $info.Arguments = ($Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    # GIT_DIR und aehnliche Variablen (gesetzt in Hooks) haben Vorrang vor
    # "git -C": Der Test schriebe seine Commits sonst in das echte Repository.
    foreach ($name in @($info.EnvironmentVariables.Keys | Where-Object { $_ -like 'GIT_*' })) {
        $info.EnvironmentVariables.Remove($name)
    }
    foreach ($name in $Environment.Keys) { $info.EnvironmentVariables[$name] = $Environment[$name] }
    # PowerShell 5.1 schreibt bei UTF-8-Konsole ein BOM an den Anfang von stdin.
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and [Console]::InputEncoding.GetPreamble().Length -gt 0) {
        $previousEncoding = [Console]::InputEncoding
        [Console]::InputEncoding = New-Object Text.UTF8Encoding $false
        try { $process = [Diagnostics.Process]::Start($info) }
        finally { [Console]::InputEncoding = $previousEncoding }
    }
    else { $process = [Diagnostics.Process]::Start($info) }
    # Beide Stroeme gleichzeitig lesen, sonst kann ein voller Puffer blockieren.
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    # Bytes statt Pipeline: PowerShell 5.1 haengt sonst CRLF an.
    $bytes = [Text.Encoding]::ASCII.GetBytes($InputText)
    $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $process.StandardInput.Close()
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Out = $stdout.Result; Err = $stderr.Result }
}

function New-EventLine {
    param([int] $Minute, [string] $Name, [string] $Run, [string] $Commit, [string] $Previous = '', [int] $Code = 0)
    $time = $start.AddMinutes($Minute).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $before = 'null'
    if ($Previous -ne '') { $before = '"' + $Previous + '"' }
    return '{"v":1,"time":"' + $time + '","event":"' + $Name + '","run":"' + $Run + '","commit":"' + $Commit +
        '","previous":' + $before + ',"exit":' + $Code + '}'
}

function Invoke-Subject {
    param([string[]] $Lines, [int] $AsOfMinute = 100000, [string[]] $Extra = @(), [string] $Repository = $repo, [hashtable] $Environment = @{})
    [IO.File]::WriteAllText($eventsFile, (($Lines | ForEach-Object { $_ + "`n" }) -join ''))
    $asOf = $start.AddMinutes($AsOfMinute).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $arguments = @('-NoProfile')
    if ($env:OS -eq 'Windows_NT') { $arguments += @('-ExecutionPolicy', 'Bypass') }
    $arguments += @('-File', $subject, '-EventsPath', $eventsFile, '-RepositoryPath', $Repository, '-AsOf', $asOf)
    return Invoke-Native $engine ($arguments + $Extra) '' $Environment
}

function Assert-Value {
    param([string] $Label, $Actual, $Expected)
    $same = $false
    if ($null -eq $Expected) { $same = $null -eq $Actual }
    elseif ($null -ne $Actual) { $same = [Math]::Abs([double] $Actual - [double] $Expected) -lt 0.001 }
    Write-Result $Label $same "erwartet '$Expected', erhalten '$Actual'"
}

function Assert-Failure {
    param([string] $Label, $Result, [int] $Code, [string] $Reason)
    $ok = $Result.Code -eq $Code -and $Result.Err.Contains($Reason) -and $Result.Out -eq ''
    Write-Result $Label $ok "erwartet Exit $Code mit '$Reason', erhalten Exit $($Result.Code): $($Result.Err)"
}

try {
    New-Item -ItemType Directory -Path $repo | Out-Null
    $init = Invoke-Native 'git' @('init', '--quiet', $repo)
    if ($init.Code -ne 0) { throw "git init gescheitert: $($init.Err)" }

    # Nummer, Minute und geaenderte Dateien je Commit; der Inhalt ist die
    # Nummer. 10 ist unten der Commit ohne gemeinsame Historie.
    $history = @(
        @(1, 0, 'deploy/staging.json', 'src/a.cs', 'compose.yaml'),  # Ausgangsstand
        @(2, 60, 'src/a.cs'),                                        # Image
        @(3, 120, 'docs/x.md', 'scripts/server/lib/y.sh'),           # zaehlt nicht
        @(4, 180, 'compose.yaml'),                                   # Konfiguration
        @(5, 240, 'deploy/staging.json'),                            # Freigabe api b
        @(6, 300, 'deploy/staging.json', 'src/a.cs'),                # Freigabe api c und Image
        @(7, 360, 'src/a.cs', 'compose.yaml'),                       # Image und Konfiguration
        @(8, 420, 'deploy/staging.json'),                            # Freigabe api d
        @(9, 480, 'nginx/snippets/tls.conf'),                        # Konfiguration
        @(11, 540, 'src/a.cs'),                                      # Image api
        @(12, 560, 'deploy/staging.json'),                           # nur Namensraum, alte Digests
        @(13, 580, 'docker/lego/Dockerfile'),                        # Image lego
        @(14, 600, 'deploy/staging.json'),                           # Freigabe lego b
        @(15, 620, 'deploy/staging.json'),                           # api zurueck auf c
        @(16, 640, 'deploy/staging.json')                            # Freigabe api e
    )
    # Namensraum und Digests (api, nginx, lego) je Freigabe; ein Buchstabe
    # steht fuer 64 gleiche Hex-Zeichen.
    $releaseContent = @{
        1 = @('alt', 'a', 'a', 'a'); 5 = @('alt', 'b', 'a', 'a'); 6 = @('alt', 'c', 'a', 'a')
        8 = @('alt', 'd', 'a', 'a'); 12 = @('neu', 'd', 'a', 'a'); 14 = @('neu', 'd', 'a', 'b')
        15 = @('neu', 'c', 'a', 'b'); 16 = @('neu', 'e', 'a', 'b')
    }
    $stream = New-Object Text.StringBuilder
    $parent = 0
    foreach ($entry in $history) {
        $number = $entry[0]
        $seconds = $start.AddMinutes($entry[1]).ToUnixTimeSeconds()
        [void] $stream.Append("commit refs/heads/main`nmark :$number`ncommitter Test <test@example.invalid> $seconds +0000`ndata 0`n")
        if ($parent -gt 0) { [void] $stream.Append("from :$parent`n") }
        foreach ($file in $entry[2..($entry.Count - 1)]) {
            $content = "$number"
            if ($file -eq 'deploy/staging.json') {
                $space, $api, $nginx, $lego = $releaseContent[$number]
                $content = "{`n  `"images`": {`n    `"api`": `"ghcr.io/$space/s@sha256:$($api * 64)`",`n" +
                    "    `"nginx`": `"ghcr.io/$space/s-nginx@sha256:$($nginx * 64)`",`n" +
                    "    `"lego`": `"ghcr.io/$space/s-lego@sha256:$($lego * 64)`"`n  }`n}`n"
            }
            [void] $stream.Append("M 100644 inline $file`ndata $($content.Length)`n$content`n")
        }
        [void] $stream.Append("`n")
        $parent = $number
    }
    # Ein Commit ohne gemeinsame Historie.
    [void] $stream.Append("commit refs/heads/other`nmark :10`ncommitter Test <test@example.invalid> $($start.ToUnixTimeSeconds()) +0000`ndata 0`nM 100644 inline z`ndata 1`nz`n`n")
    $marks = Join-Path $work 'marks'
    $import = Invoke-Native 'git' @('-C', $repo, 'fast-import', '--quiet', "--export-marks=$marks") $stream.ToString()
    if ($import.Code -ne 0) { throw "git fast-import gescheitert: $($import.Err)" }
    $c = @{}
    foreach ($line in [IO.File]::ReadAllLines($marks)) {
        $mark, $sha = $line -split ' '
        $c[[int] $mark.Substring(1)] = $sha
    }

    Write-Output '== Alle Kennzahlen'
    $lines = @(
        (New-EventLine 200 'deployed' '101' $c[4] $c[1]),
        (New-EventLine 250 'deployed' '102' $c[5] $c[4]),
        (New-EventLine 330 'deployed' '103' $c[6] $c[5]),
        (New-EventLine 430 'rolled_back' '104' $c[8] $c[6] 9),
        (New-EventLine 500 'deployed' '105' $c[9] $c[6]),
        (New-EventLine 600 'unhealthy' '105' $c[9] '' 12),
        (New-EventLine 660 'recovered' '105' $c[9]),
        (New-EventLine 700 'unhealthy' '105' $c[9] '' 12)
    )
    # Genau zwei Wochen nach dem ersten Ereignis.
    $twoWeeks = 200 + 14 * 1440
    $result = Invoke-Subject $lines $twoWeeks @('-AsJson')
    Write-Result 'Exit 0' ($result.Code -eq 0) "Exit $($result.Code): $($result.Err)"
    if ($result.Code -eq 0) {
        $values = $result.Out | ConvertFrom-Json
        Assert-Value 'vier Deploys' $values.deployments 4
        Assert-Value 'zwei Deploys je Woche' $values.deploymentsPerWeek 2
        # c4 20; c1 250 und c2 190 (Image kommt mit c5); c6 200 und c7 140
        # (Image kommt mit c8, ausgerollt mit c9); c9 20.
        Assert-Value 'sechs Aenderungen mit Lead Time' $values.leadTimeCount 6
        Assert-Value 'Lead Time: Median aus 20 20 140 190 200 250' $values.leadTimeMedian 165
        Assert-Value 'fuenf versuchte Freigaben' $values.attemptedReleases 5
        Assert-Value 'eine von fuenf gescheitert: 20 %' $values.changeFailureRate 20
        Assert-Value 'eine beendete Stoerung (rolled_back ist keine)' $values.outageCount 1
        Assert-Value 'Recovery Time 60 min' $values.recoveryTimeMedian 60
        Assert-Value 'offene Stoerung zaehlt bis AsOf' $values.openOutageMinutes ($twoWeeks - 700)
    }
    $result = Invoke-Subject $lines $twoWeeks
    foreach ($expected in @(
            '2 je Woche (4 Deploys) - zu wenig Daten',
            '2,8 h (Median aus 6 Aenderungen)',
            '20 % (1 von 5 Freigaben)',
            '1 h (Median aus 1 Stoerungen, laengste 1 h) - zu wenig Daten',
            'ACHTUNG: Eine Stoerung dauert an')) {
        Write-Result "Bericht nennt '$expected'" $result.Out.Contains($expected) $result.Out
    }
    Write-Result 'ab fuenf Werten kein Hinweis' (-not $result.Out.Contains('6 Aenderungen) - zu wenig')) $result.Out

    Write-Output '== Wenig oder keine Daten: nie eine 0'
    $result = Invoke-Subject @((New-EventLine 130 'deployed' '101' $c[3] $c[2])) 200
    Write-Result 'nur Doku und Skripte: keine Lead Time' ($result.Out -match 'Lead Time +keine Daten') $result.Out
    Write-Result 'keine Stoerung: keine Recovery Time' ($result.Out -match 'Recovery Time +keine Daten') $result.Out
    Write-Result 'unter einer Woche: keine Hochrechnung' ($result.Out.Contains('1 Deploys - Zeitraum unter einer Woche')) $result.Out
    $result = Invoke-Subject @((New-EventLine 200 'deployed' '101' $c[4])) 300 @('-AsJson')
    Assert-Value 'erster Deploy ohne Vorgaenger: keine Lead Time' ($result.Out | ConvertFrom-Json).leadTimeCount 0
    $result = Invoke-Subject @((New-EventLine 10 'unhealthy' '101' $c[1] '' 12)) 20
    Write-Result 'kein Deploy: keine Change Failure Rate' ($result.Out -match 'Change Failure Rate +keine Daten') $result.Out

    Write-Output '== Commit mit Image und Konfiguration'
    # c7 aendert beides und wird vor der Freigabe seines Images ausgerollt.
    $early = New-EventLine 400 'deployed' '101' $c[7] $c[6]
    $result = Invoke-Subject @($early) 420 @('-AsJson')
    Assert-Value 'nur Konfiguration angekommen: zaehlt noch nicht' ($result.Out | ConvertFrom-Json).leadTimeCount 0
    $result = Invoke-Subject @($early, (New-EventLine 430 'deployed' '102' $c[8] $c[7])) 440 @('-AsJson')
    $values = $result.Out | ConvertFrom-Json
    Assert-Value 'mit dem Image: c6 und c7' $values.leadTimeCount 2
    Assert-Value 'mit dem Image: Median aus 130 und 70' $values.leadTimeMedian 100

    Write-Output '== Nur ein neuer Digest liefert ein Image aus'
    $renamed = New-EventLine 570 'deployed' '101' $c[12] $c[9]
    $result = Invoke-Subject @($renamed) 700 @('-AsJson')
    Assert-Value 'staging.json geaendert, Digests alt: keine Lead Time' ($result.Out | ConvertFrom-Json).leadTimeCount 0
    $result = Invoke-Subject @($renamed, (New-EventLine 610 'deployed' '102' $c[14] $c[12])) 700 @('-AsJson')
    $values = $result.Out | ConvertFrom-Json
    Assert-Value 'nur lego neu: src wartet weiter' $values.leadTimeCount 1
    Assert-Value 'nur lego neu: 30 min' $values.leadTimeMedian 30
    # c9 20, c6 200, c7 140; dann lego c13 50 (api kehrt zu c zurueck: nichts);
    # dann api e: nur c11 110, c6 und c7 sind schon gezaehlt.
    $result = Invoke-Subject @(
        (New-EventLine 500 'deployed' '101' $c[9] $c[6]),
        (New-EventLine 630 'deployed' '102' $c[15] $c[9]),
        (New-EventLine 650 'deployed' '103' $c[16] $c[15])) 700 @('-AsJson')
    $values = $result.Out | ConvertFrom-Json
    Assert-Value 'Rueckkehr zu altem Image: fuenf Aenderungen' $values.leadTimeCount 5
    Assert-Value 'Rueckkehr zu altem Image: Median aus 20 50 110 140 200' $values.leadTimeMedian 110

    Write-Output '== Aufruf und Umgebung'
    $below = Join-Path $repo 'unterordner'
    New-Item -ItemType Directory -Path $below | Out-Null
    $result = Invoke-Subject $lines $twoWeeks @('-AsJson') $below
    Assert-Value 'Aufruf aus einem Unterordner: gleiche Lead Time' ($result.Out | ConvertFrom-Json).leadTimeMedian 165
    Assert-Failure 'GIT_DIR gesetzt' (Invoke-Subject $lines $twoWeeks @() $repo @{ GIT_DIR = $work }) 2 'GIT_DIR ist gesetzt'

    Write-Output '== Versuche und Stoerungen'
    $result = Invoke-Subject @(
        (New-EventLine 200 'failed' '101' $c[4] $c[1] 10),
        (New-EventLine 205 'rolled_back' '101' $c[4] $c[1] 9),
        (New-EventLine 210 'failed' '101' $c[4] $c[1] 10),
        (New-EventLine 240 'deployed' '101' $c[4] $c[1])) 300 @('-AsJson')
    $values = $result.Out | ConvertFrom-Json
    Assert-Value 'mehrere Versuche: eine Freigabe' $values.attemptedReleases 1
    Assert-Value 'spaeter doch ausgerollt: bleibt gescheitert' $values.failedReleases 1
    Assert-Value 'failed: zwei Stoerungen (Ende durch Rueckweg und Deploy)' $values.outageCount 2
    Assert-Value 'Median aus 5 und 30 min' $values.recoveryTimeMedian 17.5

    Write-Output '== Fehler (fail closed)'
    $good = New-EventLine 200 'deployed' '101' $c[4] $c[1]
    Assert-Failure 'leeres Protokoll' (Invoke-Subject @()) 3 'Protokoll ist leer'
    Assert-Failure 'abgeschnittene Zeile' (Invoke-Subject @($good, '{"v":1,"time":"2026-0')) 3 'Zeile 2 im Protokoll ist ungueltig'
    Assert-Failure 'unbekanntes Ereignis' (Invoke-Subject @($good.Replace('deployed', 'skipped'))) 3 'Zeile 1 im Protokoll ist ungueltig'
    Assert-Failure 'andere Formatversion' (Invoke-Subject @($good.Replace('"v":1', '"v":2'))) 3 'Zeile 1 im Protokoll ist ungueltig'
    Assert-Failure 'unmoegliches Datum' (Invoke-Subject @($good.Replace('2026-01-05', '2026-13-05'))) 3 'keine gueltige Zeit'
    Assert-Failure 'Zeit laeuft rueckwaerts' (Invoke-Subject @($good, (New-EventLine 199 'unhealthy' '101' $c[4] '' 12))) 3 'aelter als die Zeile davor'
    Assert-Failure 'Ereignis nach AsOf' (Invoke-Subject @($good) 100) 3 'nach dem Ende des Zeitraums'
    Assert-Failure 'Commit fehlt lokal' (Invoke-Subject @((New-EventLine 200 'deployed' '101' ('a' * 40) $c[1]))) 4 'fehlt lokal'
    Assert-Failure 'keine gemeinsame Historie' (Invoke-Subject @((New-EventLine 200 'deployed' '101' $c[4] $c[10]))) 4 'kein Vorgaenger'
    Assert-Failure 'Deploy vor dem Commit' (Invoke-Subject @((New-EventLine 170 'deployed' '101' $c[4] $c[1]))) 4 'juenger als sein Deploy'
    Assert-Failure 'kein Repository' (Invoke-Subject @($good) 300 @() $work) 2 'Kein git-Repository'

    Write-Output '== Gleichstand mit dem Freigabe-Bundle'
    $rules = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../server/lib/release-rules.sh'))
    $block = [regex]::Match($rules, '(?s)readonly -a RELEASE_FILES=\((.*?)\r?\n\)')
    $files = @([regex]::Matches($block.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    Write-Result 'RELEASE_FILES gelesen' ($files.Count -ge 2) "$($files.Count) Dateien"
    $source = [IO.File]::ReadAllText($subject)
    $paths = @()
    foreach ($pattern in @('(?s)\$ImagePaths = \[ordered\]@\{(.*?)\n\}', '(?s)\$ConfigPaths = @\((.*?)\)')) {
        $list = [regex]::Match($source, $pattern)
        Write-Result 'Pfadliste gelesen' $list.Success $pattern
        $paths += @([regex]::Matches($list.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    }
    foreach ($file in $files) {
        if ($file -eq 'deploy/staging.json') { continue }
        $covered = @($paths | Where-Object { $file -eq $_ -or $file.StartsWith("$_/") }).Count -gt 0
        Write-Result "$file wird gezaehlt" $covered 'fehlt in ImagePaths und ConfigPaths'
    }
    foreach ($path in $paths) {
        $exists = Test-Path -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) $path)
        Write-Result "Pfad $path existiert" $exists 'nicht im Repository'
    }
}
finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}

Write-Output ''
Write-Output "Ergebnis: $failures Abweichung(en)"
if ($failures -gt 0) { exit 3 }
exit 0
