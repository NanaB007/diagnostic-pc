# Tests de la version Windows (Windows PowerShell 5.1) :
#   powershell -STA -ExecutionPolicy Bypass -File tests\test_windows.ps1
# Charge l'appli SANS ouvrir la fenêtre, lance la vraie analyse, affiche toutes les pages et exporte 2 rapports.
$source = Join-Path $PSScriptRoot '..\Diagnostic-PC.ps1'
$echecs = 0
function Verifier($nom, $ok) { if ($ok) { Write-Host "OK     $nom" } else { Write-Host "ECHEC  $nom"; $script:echecs++ } }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('diag-' + [guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
$code = [IO.File]::ReadAllText($source)
$code = $code -replace '\[void\]\$win\.ShowDialog\(\)', '' -replace '(?m)^    Start-Process \$f\r?$', '    $script:DernierRapport = $f'
$copie = Join-Path $tmp 'Diagnostic-PC.ps1'
[IO.File]::WriteAllText($copie, $code, (New-Object Text.UTF8Encoding($true)))
Copy-Item (Join-Path $PSScriptRoot '..\langues'), (Join-Path $PSScriptRoot '..\outils') $tmp -Recurse
. $copie
$ErrorActionPreference = 'SilentlyContinue'   # comme dans l'appli : une info absente n'arrete rien
$script:Langue = 'fr'; Charger-Langue
$script:DemandeFaite = $true
function Attendre([int]$secondes = 120) {
    # Laisse vivre l'interface et mesure le plus long moment ou elle ne repond pas
    $fin = (Get-Date).AddSeconds($secondes); $chrono = [Diagnostics.Stopwatch]::StartNew(); $script:Gel = 0; $dernier = 0
    while ($script:Fond -and (Get-Date) -lt $fin) {
        $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
        $la = $chrono.ElapsedMilliseconds; if ($script:Fond -and $la - $dernier -gt $script:Gel) { $script:Gel = $la - $dernier }; $dernier = $la
        Start-Sleep -Milliseconds 15
    }
    -not $script:Fond
}

# ---- Analyse en arriere-plan
Lancer-Analyse
Verifier 'fenetre utilisable pendant l analyse' ($null -ne $script:Fond -and $null -ne $script:TxtEtape)
$fini = Attendre
Verifier "analyse en arriere-plan finie, gel maximal $($script:Gel) ms" ($fini -and $script:Gel -lt 700)
Verifier 'resultats transmis' ($script:Pages[$P_Accueil].Count -ge 3 -and $script:Pages[$P_Check][0].Data.Count -ge 10 -and $script:InfoPC -and $BtnRescan.IsEnabled -and $Menu.Items.Count -eq $NomsPages.Count)
$timer.Stop()

# ---- Un plantage = une ligne
$d0 = Get-Date '2026-01-01 10:00'
$ev = foreach ($x in @(41, 0), @(6008, 1), @(1001, 2), @(41, 600)) { [pscustomobject]@{ Id = $x[0]; TimeCreated = $d0.AddMinutes($x[1]) } }
$g = @(Grouper-Plantages $ev)
Verifier 'plantages regroupes' ($g.Count -eq 2 -and $g[1].Type -like '*BSOD*')
Verifier 'aucun plantage' (@(Grouper-Plantages $null).Count -eq 0)

# ---- Couleurs
Verifier 'batterie a 100 % en vert' ((Couleur-Pct 100 -Inverse) -eq $C.vert)
Verifier 'disque plein en rouge' ((Couleur-Pct 95) -eq $C.rouge)
function Textes($e) { if ($e -is [Windows.Controls.TextBlock]) { $e }; if ($e -is [Windows.Controls.Panel]) { foreach ($x in $e.Children) { Textes $x } } elseif ($e -is [Windows.Controls.Border]) { Textes $e.Child } }
$sp = New-Object Windows.Controls.StackPanel
Rendu-Table $sp @([pscustomobject]@{ A = 'x'; B = OK 'y' })
$t = @(Textes $sp)
Verifier 'texte des tableaux visible' ($t.Count -eq 4 -and -not @($t | Where-Object { $null -eq $_.Foreground }).Count)

# ---- Signature de l'installateur PawnIO
$exe = Join-Path $tmp 'PawnIO_setup.exe'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest 'https://github.com/namazso/PawnIO.Setup/releases/latest/download/PawnIO_setup.exe' -OutFile $exe -UseBasicParsing
$sig = Get-AuthenticodeSignature $exe
Verifier "signature PawnIO ($($sig.Status))" ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'namazso')

# ---- Analyse reelle + toutes les pages
Scan-Tout
Verifier 'analyse : toutes les pages existent' ($script:Pages.Count -eq $NomsPages.Count)
foreach ($p in $NomsPages) {
    $err = ''
    try { Afficher-Page $p } catch { $err = $_.Exception.Message }
    $vides = @(Textes $Contenu | Where-Object { $_.Text -and $null -eq $_.Foreground })
    Verifier "page $($p -replace '[^\p{L} &]', '') $err" (-not $err -and $Contenu.Children.Count -gt 0 -and -not $vides.Count)
}

# ---- Conseils, verdict, evolution
$sans = @([regex]::Matches($code, "Alerte '(?:rouge|orange)' \(?(?:'((?:[^']|'')+)'|""([^""]+))") | ForEach-Object { ($_.Groups[1].Value + $_.Groups[2].Value) -replace '\$\([^)]*\)+|\{0[^}]*\}', 'X' } | Where-Object { -not (Conseil $_) })
Verifier "un conseil pour chaque alerte $($sans -join ' | ')" (-not $sans.Count)
$m1 = '{"Batterie":90,"Libre":40,"Usure":[{"Nom":"SSD A","Val":3}],"Plantages":0,"Alertes":1}' | ConvertFrom-Json
$m2 = '{"Batterie":85,"Libre":40,"Usure":[{"Nom":"SSD A","Val":4}],"Plantages":0,"Alertes":0}' | ConvertFrom-Json
$cmp = @(Comparer-Mesures $m1 $m2)
Verifier 'evolution calculee' ($cmp.Count -eq 5 -and $cmp[0].'Évolution' -eq (Warn '-5 %') -and $cmp[4].'Évolution' -eq (OK '-1'))
$hist = Get-ChildItem $DossRap -Filter 'historique-*.jsonl' | Select-Object -First 1
$vieux = [IO.File]::ReadAllText($hist.FullName) -replace '"Jour":"[^"]+"', '"Jour":"2026-01-02"'
[IO.File]::WriteAllText($hist.FullName, $vieux)
Scan-Tout
Verifier 'evolution affichee' (@($script:Pages[$P_Accueil] | Where-Object { $_.Titre -like '*depuis le 02/01/2026' }).Count -eq 1)
Scan-Tout
Verifier 'une mesure par jour' ([IO.File]::ReadAllLines($hist.FullName).Count -eq 2)

# ---- Test de refroidissement (fausse temperature)
$script:fausse = 50.0
function Temp-Cpu { $script:fausse }
Demarrer-Stress 4; Start-Sleep 1
$proc = [Diagnostics.Process]::GetCurrentProcess(); $avantCpu = $proc.TotalProcessorTime.TotalSeconds
Start-Sleep 2; $proc.Refresh()
Verifier 'le processeur travaille' (($proc.TotalProcessorTime.TotalSeconds - $avantCpu) -gt 1)
$script:fausse = 72.0; Suivre-Stress; Start-Sleep 2; Suivre-Stress
Verifier 'test termine : tres bon' (-not $script:Stress -and (@($script:Pages[$P_Outils])[0].Data[2].'Résultat' -eq '✔ Très bon'))
Demarrer-Stress 30; $script:fausse = 96.0; Suivre-Stress
Verifier 'arret de securite a 95' (-not $script:Stress -and @($script:Alertes | Where-Object { $_.Msg -like 'Refroidissement insuffisant*' }).Count -eq 1)
Demarrer-Stress 30; $script:fausse = $null; Suivre-Stress
Verifier 'arret si temperature perdue' (-not $script:Stress)
$script:fausse = 52.0

# ---- Connexion
$ok = Demarrer-Fond 'Mesurer-Connexion' { param($rows) Bloc-Outils 'Résultat du test de connexion' $rows }
Verifier 'un seul travail a la fois' ($ok -and -not (Demarrer-Fond '1' { }))
[void](Attendre)
Verifier 'test de connexion : 3 lignes' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*connexion' })[0].Data.Count -ge 3)

# ---- Disque
$script:MesureD = $null
[void](Demarrer-Fond "Mesurer-Disque '$tmp'" { param($m) $script:MesureD = $m; Finir-Disque $m })
[void](Attendre)
Verifier "disque : $([int]$script:MesureD.Lecture) / $([int]$script:MesureD.Ecriture) / $([math]::Round($script:MesureD.Petits, 1)) Mo/s $($script:MesureD.Erreur)" ($script:MesureD.Lecture -gt 1 -and $script:MesureD.Ecriture -gt 1 -and $script:MesureD.Petits -gt 0)
Verifier 'fichier temporaire efface' (-not @(Get-ChildItem $tmp -Filter 'diagnostic-pc-*.tmp').Count)
Verifier 'verdict disque' ((Juger-Disque @{ Lecture = 40; Ecriture = 30; Petits = 0.5 })[-1].'Résultat' -eq '⚠ Lent' -and (Juger-Disque @{ Lecture = 3000; Ecriture = 1; Petits = 1 })[-1].'Résultat' -like '✔*NVMe*')

# ---- Carte graphique (fausses mesures)
$script:tg = 60.0; $script:chg = 99.0
function Temp-GpuMax { $script:tg }
function Charge-Gpu { $script:chg }
function Verdict-Gpu { @($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*graphique' })[0].Data[-1].'Résultat' }
Demarrer-TestGpu 2; $script:TestGpu.Fin = [DateTime]::UtcNow.AddSeconds(2)
Verifier 'fichier pour la page GPU' ([IO.File]::ReadAllText((Join-Path $DossRap 'gpu-etat.js')) -match '^recevoir\(\{.*"fini":false.*\}\);$')
Start-Sleep -Milliseconds 1300; $script:tg = 72.0; Suivre-TestGpu; Start-Sleep 1; Suivre-TestGpu
Verifier 'GPU : tres bon' ((Verdict-Gpu) -eq '✔ Très bon')
$script:chg = 5.0; Demarrer-TestGpu 2; $script:TestGpu.Fin = [DateTime]::UtcNow; Suivre-TestGpu
Verifier 'GPU : pas assez travaille' ((Verdict-Gpu) -like '⚠ Test non valable*')
$script:chg = 99.0; Demarrer-TestGpu 60; $script:tg = 89.0; Suivre-TestGpu
Verifier 'GPU : arret a 88' (-not $script:TestGpu -and (Verdict-Gpu) -like '✖*' -and [IO.File]::ReadAllText((Join-Path $DossRap 'gpu-etat.js')) -match '"fini":true')
Retirer-Alerte 'Carte graphique * chaude*'; $script:tg = 55.0
Verifier 'test de connexion' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*connexion' }).Count -eq 1)

# ---- Resume et themes
$res = Texte-Resume
Verifier 'resume sans nom du PC' ($res -match 'Processeur' -and $res.IndexOf($env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase) -lt 0)
function Capturer($nom) {
    if (-not $env:DIAG_CAPTURES) { return }
    $racineUI = $win.FindName('Racine'); $taille = New-Object Windows.Size 1250, 860
    foreach ($i in 1, 2) { $racineUI.Measure($taille); $racineUI.Arrange((New-Object Windows.Rect $taille)); $racineUI.UpdateLayout(); $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    $img = New-Object Windows.Media.Imaging.RenderTargetBitmap 1250, 860, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $img.Render($racineUI)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    $flux = [IO.File]::Create((Join-Path $env:DIAG_CAPTURES "$nom.png")); $enc.Save($flux); $flux.Close()
}
foreach ($th in 'sombre', 'clair') {
    $Menu.SelectedItem = $P_Outils
    Changer-Reglage 'Theme' $th; Changer-Reglage 'Couleur' $(if ($th -eq 'clair') { 'violet' } else { 'noir' })
    foreach ($duo in @($P_Accueil, 'accueil'), @($P_Check, 'checklist'), @($P_Outils, 'outils')) {
        $Menu.SelectedItem = $duo[0]; Afficher-Page $duo[0]
        Capturer "windows-$($duo[1])-$th"
        $vides = @(Textes $Contenu | Where-Object { $_.Text -and $null -eq $_.Foreground })
        Verifier "theme $th, $($duo[1])" (-not $vides.Count)
    }
}
# Image de la page d'accueil du projet, avec des donnees d'exemple
if ($env:DIAG_CAPTURES) {
    Changer-Reglage 'Theme' 'sombre'; Changer-Reglage 'Couleur' 'noir'
    $script:Alertes.Clear(); Alerte 'orange' 'Le lecteur C: est plein à 91 %.'
    $script:Pages[$P_Accueil].Clear()
    TabB $P_Accueil '📈 Évolution depuis le 12/11/2026' (Comparer-Mesures $m1 $m2)
    $Menu.SelectedItem = $P_Accueil; Afficher-Page $P_Accueil; Statut 'Analyse terminée'
    Capturer 'windows'
    Changer-Reglage 'Couleur' 'violet'
}
Verifier 'reglages enregistres' (([IO.File]::ReadAllText($FichierReglages) | ConvertFrom-Json).Couleur -eq 'violet')

# ---- Anglais : aucun mot francais ne doit rester a l'ecran
$script:Langue = 'en'; Charger-Langue
$fr = '[éèêàçùœÉÀ«]|\b(le|la|les|des|du|une|est|pas|sur|pour|avec|dans|aucune?|et|ou|ton|carte|disque|mise|processeur|libre|lancer|tester|ventilateurs?|erreurs?)\b'
$reste = New-Object Collections.Generic.HashSet[string]
$script:Alertes.Clear(); foreach ($x in 'Batterie usée : 45 % de sa capacité d''origine.', 'SSD X usé à 85 %.', 'Refroidissement insuffisant : 96 °C en plein effort.') { Alerte 'rouge' $x }
foreach ($p in $NomsPages) {
    Afficher-Page $p
    foreach ($x in Textes $Contenu) { if ($x.Text -match $fr -and $x.Text -notmatch 'Français|HWiNFO\\') { [void]$reste.Add($x.Text) } }
}
foreach ($x in Textes $Contenu) { }
Verifier "anglais complet $($reste -join ' || ')" (-not $reste.Count)
Verifier 'unites' ((T '12,5 Go') -eq '12,5 GB' -and (T 'Le test de la RAM') -and (T '⚠ À surveiller') -eq '⚠ Keep an eye on it')
$Menu.SelectedItem = $P_Outils; Afficher-Page $P_Outils; Capturer 'windows-outils-en'
$resEn = Texte-Resume
Verifier 'resume en anglais' ($resEn -match 'PC Diagnostic of' -and $resEn -notmatch $fr)
Exporter-Html
$htmlEn = [Net.WebUtility]::HtmlDecode([regex]::Replace([IO.File]::ReadAllText($script:DernierRapport), '<style>.*?</style>|<[^>]+>', "`n"))
$resteH = @($htmlEn -split "`n" | Where-Object { $_ -match $fr } | Select-Object -Unique)
Verifier "rapport anglais $($resteH -join ' || ')" (-not $resteH.Count)
$script:Langue = 'fr'; Charger-Langue

# ---- Export
Exporter-Html
$complet = [IO.File]::ReadAllText($script:DernierRapport)
Verifier 'rapport complet' ($complet.Contains($env:COMPUTERNAME))
Exporter-Html -Partage
$partage = [IO.File]::ReadAllText($script:DernierRapport)
Verifier 'rapport partage sans nom du PC' ($partage.IndexOf($env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase) -lt 0)
Verifier 'rapport partage : infos masquees' ([Net.WebUtility]::HtmlDecode($partage).Contains('[masqué]'))
$mac = @(Get-NetAdapter -Physical | ForEach-Object MacAddress) + @(Get-NetAdapter | ForEach-Object MacAddress) | Where-Object { $_ }
Verifier 'rapport partage sans adresse MAC' (-not @($mac | Where-Object { $partage.Contains($_) }).Count)

$log = Join-Path $tmp 'Rapports\erreurs.log'
if (Test-Path $log) { Write-Host '--- erreurs.log'; Get-Content $log }
Write-Host "$echecs echec(s)"
exit $echecs
