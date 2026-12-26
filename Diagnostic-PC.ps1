#Requires -Version 5.1
<#
    DIAGNOSTIC PC - interface graphique portable (clé USB)
    Lancer via LANCER-DIAGNOSTIC.bat (droits administrateur demandés automatiquement).
#>

$Version = '10.0'
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

$Racine  = Split-Path -Parent $MyInvocation.MyCommand.Path
$DossRap = Join-Path $Racine 'Rapports'
$DossLHM = Join-Path $Racine 'LibreHardwareMonitor'
New-Item -ItemType Directory -Force -Path $DossRap, $DossLHM | Out-Null
$FichierLog = Join-Path $DossRap 'erreurs.log'

$EstAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# =====================================================================
#  RÉGLAGES ET LANGUE
# =====================================================================
$FichierReglages = Join-Path $DossRap 'reglages.json'
$script:Reglages = @{ Theme = 'pc'; Couleur = 'noir'; Langue = 'pc' }
if (Test-Path $FichierReglages) {
    $lu = try { [IO.File]::ReadAllText($FichierReglages) | ConvertFrom-Json } catch { $null }
    if ($lu.Theme -in 'pc', 'sombre', 'clair') { $script:Reglages.Theme = $lu.Theme }
    if ($lu.Langue -in 'pc', 'fr', 'en') { $script:Reglages.Langue = $lu.Langue }
    if ($lu.Couleur -in 'noir', 'bleu', 'violet') { $script:Reglages.Couleur = $lu.Couleur }
}
# Le français est la langue du code. En anglais, T traduit chaque texte au moment de l'afficher
# avec langues\en.json : « textes » (phrases fixes) puis « motifs » (phrases avec un nombre ou un nom).
$script:Langue = $script:Reglages.Langue
if ($script:Langue -eq 'pc') { $script:Langue = $(if ((Get-UICulture).TwoLetterISOLanguageName -eq 'fr') { 'fr' } else { 'en' }) }
$script:Textes = $null; $script:MemoT = @{}
function Charger-Langue {
    $script:MemoT = @{}; $script:Textes = $null
    if ($script:Langue -ne 'en') { return }
    try {
        $j = [IO.File]::ReadAllText((Join-Path $Racine 'langues\en.json')) | ConvertFrom-Json
        $script:Textes = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        foreach ($x in $j.textes.PSObject.Properties) { $script:Textes[$x.Name] = $x.Value }
        $script:Motifs = @(foreach ($m in $j.motifs) { , @((New-Object regex $m[0]), $m[1]) })
        $script:UnMotif = New-Object regex (($j.motifs | ForEach-Object { "(?:$($_[0]))" }) -join '|')
    } catch { $script:Langue = 'fr'; $script:Textes = $null }   # fichier absent : l'appli reste en français
}
function T([string]$s) {
    if (-not $script:Textes -or -not $s) { return $s }
    if ($script:MemoT.ContainsKey($s)) { return $script:MemoT[$s] }
    $res = $null
    if ($script:Textes.ContainsKey($s)) { $res = $script:Textes[$s] }
    elseif ($s -match '^([^\p{L}\p{N}«(\[]+)([\s\S]+)$') { $avant = $Matches[1]; $res = $avant + (T $Matches[2]) }   # symbole ou émoji devant
    elseif ($script:UnMotif.IsMatch($s)) {
        foreach ($m in $script:Motifs) {
            $g = $m[0].Match($s)
            if ($g.Success) {
                $res = $m[1]
                for ($i = 1; $i -lt $g.Groups.Count; $i++) { $res = $res.Replace("{$i}", (T $g.Groups[$i].Value)) }
                break
            }
        }
    }
    if ($null -eq $res) { $res = $s }
    $res = $res -creplace '(?<=\d) To\b', ' TB' -creplace '(?<=\d) Go\b', ' GB' -creplace '(?<=\d) Mo\b', ' MB' -creplace '(?<=\d) Ko\b', ' KB' -creplace '(?<=\d) tr/min', ' rpm'
    if ($script:MemoT.Count -gt 5000) { $script:MemoT.Clear() }
    $script:MemoT[$s] = $res
    $res
}
Charger-Langue
function Demander($texte, $titre = 'Diagnostic PC', $boutons = 'YesNo') { [System.Windows.MessageBox]::Show((T $texte), (T $titre), $boutons, 'Question') }
function Informer($texte) { [System.Windows.MessageBox]::Show((T $texte), (T 'Diagnostic PC')) | Out-Null }

# =====================================================================
#  OUTILS
# =====================================================================
function Taille([double]$o) {
    if ($o -ge 1TB) { '{0:N2} To' -f ($o / 1TB) }
    elseif ($o -ge 1GB) { '{0:N1} Go' -f ($o / 1GB) }
    elseif ($o -ge 1MB) { '{0:N0} Mo' -f ($o / 1MB) }
    elseif ($o -gt 0)   { '{0:N0} Ko' -f ($o / 1KB) }
    else { '-' }
}
function OK($t)   { "✔ $t" }
function Warn($t) { "⚠ $t" }
function Bad($t)  { "✖ $t" }
function Pct($p, $texte) { [pscustomobject]@{ __pct = [double]$p; Texte = $texte } }
# Pour les valeurs où 100 % est une bonne nouvelle (batterie, signal Wi-Fi, score)
function PctBon($p, $texte) { [pscustomobject]@{ __pct = [double]$p; Texte = $texte; Bon = $true } }
function Txt($v) { if ($null -eq $v -or "$v" -eq '') { '-' } else { "$v".Trim() } }

$P_Accueil = T '🏠  Vue d''ensemble'
$P_Live    = T '🌀  Ventilos & températures'
$P_Cpu     = T '⚙  Processeur'
$P_Ram     = T '🧠  Mémoire RAM'
$P_Gpu     = T '🎮  Carte graphique & écrans'
$P_Mb      = T '🔌  Carte mère & BIOS'
$P_Disk    = T '💾  Stockage'
$P_Net     = T '🌐  Réseau'
$P_Bat     = T '🔋  Batterie'
$P_Peri    = T '🧩  Périphériques'
$P_Sec     = T '🛡  Sécurité & santé'
$P_Log     = T '📦  Logiciels'
$P_Check   = T '✅  Checklist'
$P_Outils  = T '🧪  Outils & réglages'
$NomsPages = $P_Accueil, $P_Check, $P_Live, $P_Outils, $P_Cpu, $P_Ram, $P_Gpu, $P_Mb, $P_Disk, $P_Net, $P_Bat, $P_Peri, $P_Sec, $P_Log

$script:Pages   = [ordered]@{}
$script:Alertes = New-Object System.Collections.ArrayList
function KVB($page, $titre, $dict) { [void]$script:Pages[$page].Add([pscustomobject]@{ Type = 'kv'; Titre = $titre; Data = $dict }) }
function TabB($page, $titre, $rows) { [void]$script:Pages[$page].Add([pscustomobject]@{ Type = 'table'; Titre = $titre; Data = @($rows | Where-Object { $_ }) }) }
function TxtB($page, $titre, $texte) { [void]$script:Pages[$page].Add([pscustomobject]@{ Type = 'txt'; Titre = $titre; Data = $texte }) }
function Alerte($niveau, $msg) { [void]$script:Alertes.Add([pscustomobject]@{ Niveau = $niveau; Msg = $msg }) }
# Une ligne de checklist : OK (✔), Warn (⚠), Bad (✖) ou Info (•)
function Ligne-Etat($nom, $etat, $detail) {
    $txt = switch ($etat) { 'OK' { "✔ $detail" } 'Warn' { "⚠ $detail" } 'Bad' { "✖ $detail" } default { "• $detail" } }
    [pscustomobject]@{ 'Contrôle' = $nom; 'Résultat' = $txt }
}
# Une solution simple pour chaque problème (le premier motif trouvé gagne)
$Conseils = @(
    @{ Motif = 'PANNE IMMINENTE|santé MAUVAISE'; Texte = 'Copie tout de suite tes fichiers importants sur un autre disque, puis remplace ce disque.' }
    @{ Motif = 'santé « Attention »';      Texte = 'Sauvegarde tes fichiers et refais une analyse dans quelques jours pour voir si ça s''aggrave.' }
    @{ Motif = '^SSD .* usé';               Texte = 'Le SSD approche de sa fin de vie prévue. Garde une sauvegarde à jour et prévois son remplacement.' }
    @{ Motif = 'très chaud';                Texte = 'Vérifie que l''air circule bien autour du disque. Sur un SSD NVMe, un petit dissipateur aide beaucoup.' }
    @{ Motif = 'est plein à';               Texte = 'Paramètres > Système > Stockage : supprime les fichiers temporaires, vide la corbeille et désinstalle ce qui ne sert plus.' }
    @{ Motif = '^RAM utilisée';             Texte = 'Ferme les programmes inutiles (Ctrl + Maj + Échap montre les plus gourmands). Si ça revient souvent, ajoute de la RAM.' }
    @{ Motif = 'Carte graphique en erreur'; Texte = 'Réinstalle le pilote depuis le site de NVIDIA, AMD ou Intel, puis redémarre le PC.' }
    @{ Motif = 'problème de pilote';        Texte = 'Va dans la page Périphériques et utilise « Réparer les pilotes ».' }
    @{ Motif = 'Batterie usée';             Texte = 'L''autonomie a beaucoup baissé. La batterie peut être remplacée ; si elle gonfle, n''utilise plus le PC.' }
    @{ Motif = 'pas activé';                Texte = 'Paramètres > Système > Activation : entre ta clé ou connecte le compte Microsoft lié à ta licence.' }
    @{ Motif = 'Aucun antivirus';           Texte = 'Ouvre « Sécurité Windows » et active la protection en temps réel (gratuite et déjà installée).' }
    @{ Motif = 'arrêts brutaux';            Texte = 'Regarde les plantages dans « Sécurité & santé », puis lance le test de la RAM et le test de refroidissement.' }
    @{ Motif = 'Aucune mise à jour';        Texte = 'Paramètres > Windows Update > Rechercher des mises à jour.' }
    @{ Motif = '^Carte graphique .* chaude'; Texte = 'Ventile mieux le boîtier et enlève la poussière de la carte graphique. Vérifie que ses ventilateurs tournent.' }
    @{ Motif = '^Disque lent';             Texte = 'Ferme les logiciels qui utilisent le disque et recommence. S''il reste lent, sauvegarde tes fichiers et envisage un SSD.' }
    @{ Motif = 'Refroidissement';           Texte = 'Enlève la poussière et dégage les aérations. Si rien ne change, la pâte thermique est peut-être à refaire.' }
)
function Conseil($msg) { foreach ($x in $Conseils) { if ($msg -match $x.Motif) { return $x.Texte } } }
function Verdict {
    $graves = @($script:Alertes | Where-Object { $_.Niveau -eq 'rouge' }).Count
    $autres = $script:Alertes.Count - $graves
    if ($graves) { return [pscustomobject]@{ Niveau = 'rouge'; Titre = 'Problème à régler'; Detail = "$graves problème(s) important(s), $autres point(s) à surveiller" } }
    if ($autres) { return [pscustomobject]@{ Niveau = 'orange'; Titre = 'À surveiller'; Detail = "$autres point(s) à surveiller, rien de grave" } }
    [pscustomobject]@{ Niveau = 'vert'; Titre = 'Bon état'; Detail = 'Aucun problème détecté' }
}
# Évolution : compare l'analyse du jour à la dernière faite un autre jour sur ce PC
function Comparer-Mesures($avant, $apres) {
    function Ecart($nom, $a, $b, $unite, $mieuxHaut) {
        if ($a -isnot [ValueType] -or $b -isnot [ValueType]) { return }   # pas de batterie, par exemple
        $diff = [math]::Round([double]$b - [double]$a)
        $txt = if ($diff -eq 0) { 'Stable' } else { '{0}{1}{2}' -f $(if ($diff -gt 0) { '+' } else { '' }), $diff, $unite }
        $bon = ($diff -gt 0) -eq $mieuxHaut
        [pscustomobject]@{ 'Mesure' = $nom; 'Avant' = "$([math]::Round([double]$a))$unite"; 'Maintenant' = "$([math]::Round([double]$b))$unite"
            'Évolution' = $(if ($diff -eq 0 -or $bon) { OK $txt } else { Warn $txt }) }
    }
    Ecart 'Santé de la batterie' $avant.Batterie $apres.Batterie ' %' $true
    Ecart 'Espace libre (Windows)' $avant.Libre $apres.Libre ' %' $true
    foreach ($d in $apres.Usure) {
        $old = $avant.Usure | Where-Object { $_.Nom -eq $d.Nom } | Select-Object -First 1
        if ($old) { Ecart "Usure de $($d.Nom)" $old.Val $d.Val ' %' $false }
    }
    Ecart 'Plantages sur 30 jours' $avant.Plantages $apres.Plantages '' $false
    Ecart 'Problèmes détectés' $avant.Alertes $apres.Alertes '' $false
}
function Suivre-Evolution($mesure, $idPC) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $id = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($idPC))[0..5] | ForEach-Object { $_.ToString('x2') })
    $f = Join-Path $DossRap "historique-$id.jsonl"
    $jour = Get-Date -Format 'yyyy-MM-dd'
    $lignes = @(if (Test-Path $f) { [IO.File]::ReadAllLines($f) | Where-Object { $_ } })
    $passe = @(foreach ($l in $lignes) { try { $l | ConvertFrom-Json } catch { } })
    $avant = $passe | Where-Object { $_.Jour -ne $jour } | Select-Object -Last 1
    $mesure.Jour = $jour
    # Une seule mesure par jour, 100 jours gardés
    $garde = @($passe | Where-Object { $_.Jour -ne $jour } | Select-Object -Last 99 | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 4 }) + ($mesure | ConvertTo-Json -Compress -Depth 4)
    [IO.File]::WriteAllLines($f, [string[]]$garde)
    if ($avant) {
        $apres = $mesure | ConvertTo-Json -Compress -Depth 4 | ConvertFrom-Json
        TabB $P_Accueil "📈 Évolution depuis le $(([datetime]$avant.Jour).ToString('dd/MM/yyyy'))" (Comparer-Mesures $avant $apres)
    } else {
        TxtB $P_Accueil '📈 Évolution' 'Première analyse de ce PC. Relance l''appli un autre jour : tu verras ici ce qui a changé (batterie, disques, plantages).'
    }
}
# Un seul plantage laisse jusqu'à 3 traces au redémarrage (41, 6008, 1001) : on les regroupe
function Grouper-Plantages($evenements) {
    $groupes = New-Object System.Collections.ArrayList
    foreach ($ev in @($evenements | Where-Object { $_ } | Sort-Object TimeCreated)) {
        $type = switch ($ev.Id) { 41 { 'Arrêt brutal (coupure ou plantage)' } 6008 { 'Arrêt inattendu' } default { 'Écran bleu (BSOD)' } }
        $rang = switch ($ev.Id) { 41 { 2 } 6008 { 1 } default { 3 } }
        $der = if ($groupes.Count) { $groupes[$groupes.Count - 1] } else { $null }
        if ($der -and -not $der.Ids.Contains([int]$ev.Id) -and ($ev.TimeCreated - $der.Date).TotalMinutes -le 5) {
            [void]$der.Ids.Add([int]$ev.Id)
            if ($rang -gt $der.Rang) { $der.Rang = $rang; $der.Type = $type }
        } else {
            $ids = New-Object System.Collections.ArrayList; [void]$ids.Add([int]$ev.Id)
            [void]$groupes.Add([pscustomobject]@{ Date = $ev.TimeCreated; Type = $type; Rang = $rang; Ids = $ids })
        }
    }
    $groupes | Sort-Object Date -Descending
}
# Historique pour la courbe (200 points, environ 5 minutes)
$script:Hist = New-Object System.Collections.ArrayList
$script:Canvas = $null
$script:TickCk = 0
$script:Refresh = $false

# =====================================================================
#  ANALYSE COMPLÈTE
# =====================================================================
function Scan-Tout {
    # Si une commande plante (info absente sur ce PC), on note l'erreur et on passe à la suite
    trap { Add-Content $FichierLog "$(Get-Date) Scan : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $script:Pages = [ordered]@{}
    foreach ($p in $NomsPages) { $script:Pages[$p] = New-Object System.Collections.ArrayList }
    $script:Alertes.Clear()

    # ---------------- Système
    Statut 'Analyse du système…'
    $os   = Get-CimInstance Win32_OperatingSystem
    $cs   = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $mb   = Get-CimInstance Win32_BaseBoard
    $enc  = Get-CimInstance Win32_SystemEnclosure
    $uptime = (Get-Date) - $os.LastBootUpTime
    $portable = @($enc.ChassisTypes | Where-Object { $_ -in 8, 9, 10, 11, 14, 30, 31, 32 }).Count -gt 0
    $script:Portable = $portable
    $script:InfoPC = "$($cs.Manufacturer) $($cs.Model)"

    # ---------------- CPU
    Statut 'Analyse du processeur…'
    $cpus = @(Get-CimInstance Win32_Processor)
    foreach ($cpu in $cpus) {
        $marque = switch -Wildcard ($cpu.Manufacturer) { '*Intel*' { 'Intel' } '*AMD*' { 'AMD' } default { $cpu.Manufacturer } }
        KVB $P_Cpu $cpu.Name.Trim() ([ordered]@{
            'Marque'            = $marque
            'Modèle'            = $cpu.Name.Trim()
            'Cœurs'             = $cpu.NumberOfCores
            'Threads'           = $cpu.NumberOfLogicalProcessors
            'Fréquence de base' = '{0:N2} GHz' -f ($cpu.MaxClockSpeed / 1000)
            'Utilisation'       = Pct $cpu.LoadPercentage "$($cpu.LoadPercentage) %"
            'Socket'            = Txt $cpu.SocketDesignation
            'Cache L2'          = Taille ($cpu.L2CacheSize * 1KB)
            'Cache L3'          = Taille ($cpu.L3CacheSize * 1KB)
            'Architecture'      = $(switch ($cpu.Architecture) { 9 { 'x64 (64 bits)' } 12 { 'ARM64' } 0 { 'x86 (32 bits)' } default { $cpu.Architecture } })
            'Virtualisation'    = $(if ($cpu.VirtualizationFirmwareEnabled) { OK 'Activée' } else { 'Désactivée / inconnue' })
            'Identifiant'       = Txt $cpu.ProcessorId
        })
    }

    # ---------------- RAM
    Statut 'Analyse de la mémoire RAM…'
    $totalRam = [double]$cs.TotalPhysicalMemory
    $libreRam = [double]$os.FreePhysicalMemory * 1KB
    $pctRam   = if ($totalRam) { ($totalRam - $libreRam) / $totalRam * 100 } else { 0 }
    if ($pctRam -ge 90) { Alerte 'orange' ('RAM utilisée à {0:N0} %.' -f $pctRam) }
    $typesRam = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
    $barrettes = @(Get-CimInstance Win32_PhysicalMemory)
    $baie = Get-CimInstance Win32_PhysicalMemoryArray | Select-Object -First 1
    $typeRam = $typesRam[[int]($barrettes | Select-Object -First 1).SMBIOSMemoryType]
    $vitRam  = ($barrettes | Select-Object -First 1).ConfiguredClockSpeed
    KVB $P_Ram 'Résumé' ([ordered]@{
        'RAM totale'       = Taille $totalRam
        'Utilisée'         = Pct $pctRam ('{0:N0} % ({1} / {2})' -f $pctRam, (Taille ($totalRam - $libreRam)), (Taille $totalRam))
        'Type'             = Txt $typeRam
        'Vitesse'          = $(if ($vitRam) { "$vitRam MT/s" } else { '-' })
        'Barrettes'        = "$($barrettes.Count) installée(s)"
        'Emplacements'     = $(if ($baie.MemoryDevices) { "$($baie.MemoryDevices) au total, $([math]::Max(0, $baie.MemoryDevices - $barrettes.Count)) libre(s)" } else { '-' })
        'Maximum supporté' = $(if ($baie.MaxCapacityEx) { Taille ($baie.MaxCapacityEx * 1KB) } else { '-' })
    })
    TabB $P_Ram 'Barrettes installées' ($barrettes | ForEach-Object {
        [pscustomobject]@{
            'Emplacement' = Txt $_.DeviceLocator
            'Capacité'    = Taille $_.Capacity
            'Type'        = Txt $typesRam[[int]$_.SMBIOSMemoryType]
            'Vitesse'     = "$($_.ConfiguredClockSpeed) MT/s (max $($_.Speed))"
            'Marque'      = Txt $_.Manufacturer
            'Référence'   = Txt $_.PartNumber
            'N° de série' = Txt $_.SerialNumber
        }
    })

    # ---------------- GPU & écrans
    Statut 'Analyse de la carte graphique et des écrans…'
    $vram = @{}
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath
        if ($p.'HardwareInformation.qwMemorySize') { $vram[$p.DriverDesc] = [uint64]$p.'HardwareInformation.qwMemorySize' }
    }
    $gpus = @(Get-CimInstance Win32_VideoController)
    foreach ($g in $gpus) {
        $mem = if ($vram[$g.Name]) { $vram[$g.Name] } else { [uint64]$g.AdapterRAM }
        if ($g.ConfigManagerErrorCode -ne 0) { Alerte 'rouge' "Carte graphique en erreur : $($g.Name)" }
        KVB $P_Gpu $g.Name ([ordered]@{
            'Marque'           = Txt $g.AdapterCompatibility
            'Modèle'           = Txt $g.Name
            'Mémoire vidéo'    = Taille $mem
            'Version pilote'   = Txt $g.DriverVersion
            'Date du pilote'   = $(if ($g.DriverDate) { $g.DriverDate.ToString('dd/MM/yyyy') } else { '-' })
            'Affichage actuel' = $(if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution) x $($g.CurrentVerticalResolution) à $($g.CurrentRefreshRate) Hz" } else { 'Aucun écran sur cette carte' })
            'État'             = $(if ($g.Status -eq 'OK') { OK 'Fonctionne' } else { Bad $g.Status })
        })
    }
    $marquesEcran = @{ SAM = 'Samsung'; AUO = 'AU Optronics'; BOE = 'BOE'; LGD = 'LG Display'; GSM = 'LG'; DEL = 'Dell'; ACR = 'Acer'; AOC = 'AOC'; HWP = 'HP'; LEN = 'Lenovo'; CMN = 'Innolux'; SHP = 'Sharp'; IVO = 'InfoVision'; BNQ = 'BenQ'; PHL = 'Philips'; AUS = 'ASUS'; MSI = 'MSI'; VSC = 'ViewSonic'; IVM = 'iiyama'; SNY = 'Sony'; NCP = 'Najing CEC'; CSO = 'CSOT'; HKC = 'HKC'; GBT = 'Gigabyte'; XMI = 'Xiaomi' }
    $params = @{}
    Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBasicDisplayParams | ForEach-Object { $params[$_.InstanceName] = $_ }
    $ecrans = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID | ForEach-Object {
        $code = (-join ($_.ManufacturerName | Where-Object { $_ } | ForEach-Object { [char]$_ })).Trim()
        $nom  = (-join ($_.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ })).Trim()
        $pp   = $params[$_.InstanceName]
        $diag = if ($pp.MaxHorizontalImageSize) { '{0:N1}"' -f ([math]::Sqrt([math]::Pow($pp.MaxHorizontalImageSize, 2) + [math]::Pow($pp.MaxVerticalImageSize, 2)) / 2.54) } else { '-' }
        [pscustomobject]@{
            'Marque'   = $(if ($marquesEcran[$code]) { $marquesEcran[$code] } else { $code })
            'Modèle'   = $(if ($nom) { $nom } else { 'Écran intégré' })
            'Taille'   = $diag
            'Fabriqué' = $(if ($_.YearOfManufacture) { "$($_.YearOfManufacture)" } else { '-' })
        }
    }
    TabB $P_Gpu 'Écrans connectés' $ecrans

    # ---------------- Carte mère
    Statut 'Analyse de la carte mère…'
    KVB $P_Mb 'Carte mère' ([ordered]@{
        'Fabricant'  = Txt $mb.Manufacturer
        'Modèle'     = Txt $mb.Product
        'Version'    = Txt $mb.Version
        'N° série'   = Txt $mb.SerialNumber
    })
    $secure = Confirm-SecureBootUEFI
    KVB $P_Mb 'BIOS / UEFI' ([ordered]@{
        'Fabricant'         = Txt $bios.Manufacturer
        'Version'           = Txt $bios.SMBIOSBIOSVersion
        'Date'              = $(if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('dd/MM/yyyy') } else { '-' })
        'Mode de démarrage' = $(if ($null -ne $secure) { 'UEFI' } else { 'BIOS (Legacy) / inconnu' })
        'Secure Boot'       = $(if ($secure) { OK 'Activé' } elseif ($secure -eq $false) { Warn 'Désactivé' } else { '-' })
    })
    KVB $P_Mb 'Ordinateur' ([ordered]@{
        'Fabricant'      = Txt $cs.Manufacturer
        'Modèle'         = Txt $cs.Model
        'Type'           = $(if ($portable) { 'PC portable' } else { 'PC fixe' })
        'N° de série PC' = Txt $bios.SerialNumber
    })

    # ---------------- Stockage
    Statut 'Analyse des disques (santé SMART)…'
    Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus | ForEach-Object {
        if ($_.PredictFailure) { Alerte 'rouge' 'Un disque annonce une PANNE IMMINENTE (SMART). Sauvegarde tes fichiers !' }
    }
    $disquesResume = @(); $usures = @()
    foreach ($d in Get-PhysicalDisk | Sort-Object DeviceId) {
        $r = $d | Get-StorageReliabilityCounter
        $sante = switch ($d.HealthStatus) {
            'Healthy'   { OK 'Bonne' }
            'Warning'   { Warn 'Attention'; Alerte 'orange' "Disque $($d.FriendlyName) : santé « Attention »." }
            'Unhealthy' { Bad 'Mauvaise'; Alerte 'rouge' "Disque $($d.FriendlyName) : santé MAUVAISE, sauvegarde tes fichiers !" }
            default     { Txt $d.HealthStatus }
        }
        $temp = '-'
        if ($r.Temperature) {
            $temp = "$($r.Temperature) °C"
            if ($r.Temperature -ge 65) { $temp = Bad $temp; Alerte 'orange' "Disque $($d.FriendlyName) très chaud : $($r.Temperature) °C." }
            elseif ($r.Temperature -ge 55) { $temp = Warn $temp } else { $temp = OK $temp }
        }
        $usure = '-'
        if ($null -ne $r.Wear) {
            $usures += @{ Nom = "$($d.FriendlyName)"; Val = [double]$r.Wear }
            $usure = Pct $r.Wear "$($r.Wear) % (100 % = fin de vie)"
            if ($r.Wear -ge 80) { Alerte 'orange' "SSD $($d.FriendlyName) usé à $($r.Wear) %." }
        }
        $type = switch ($d.MediaType) { 'SSD' { 'SSD' } 'HDD' { 'Disque dur (HDD)' } default { 'Inconnu' } }
        if ($d.BusType -eq 'NVMe') { $type = 'SSD NVMe' }
        $disquesResume += "$(Taille $d.Size) $type"
        KVB $P_Disk $d.FriendlyName ([ordered]@{
            'Marque / modèle'    = Txt $d.FriendlyName
            'Type'               = $type
            'Interface'          = Txt $d.BusType
            'Capacité'           = Taille $d.Size
            'Santé'              = $sante
            'Température'        = $temp
            'Usure (SSD)'        = $usure
            'Heures d''utilisation' = $(if ($r.PowerOnHours) { '{0:N0} h (≈ {1:N0} jours)' -f $r.PowerOnHours, ($r.PowerOnHours / 24) } else { '-' })
            'Démarrages'         = $(if ($r.StartStopCycleCount) { $r.StartStopCycleCount } else { '-' })
            'Erreurs de lecture' = $(if ($null -ne $r.ReadErrorsTotal) { $r.ReadErrorsTotal } else { '-' })
            'Erreurs d''écriture' = $(if ($null -ne $r.WriteErrorsTotal) { $r.WriteErrorsTotal } else { '-' })
            'Firmware'           = Txt $d.FirmwareVersion
            'N° de série'        = Txt $d.SerialNumber
        })
    }
    TabB $P_Disk 'Partitions' (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3 OR DriveType=2' | ForEach-Object {
        $pct = if ($_.Size) { ($_.Size - $_.FreeSpace) / $_.Size * 100 } else { 0 }
        if ($_.DriveType -eq 3 -and $pct -ge 90) { Alerte 'orange' ('Le lecteur {0} est plein à {1:N0} %.' -f $_.DeviceID, $pct) }
        [pscustomobject]@{
            'Lecteur' = "$($_.DeviceID) $($_.VolumeName)"
            'Type'    = $(if ($_.DriveType -eq 2) { 'Amovible (USB)' } else { 'Interne' })
            'Format'  = Txt $_.FileSystem
            'Taille'  = Taille $_.Size
            'Libre'   = Taille $_.FreeSpace
            'Rempli'  = Pct $pct ('{0:N0} %' -f $pct)
        }
    })

    # ---------------- Réseau
    Statut 'Analyse du réseau…'
    TabB $P_Net 'Cartes réseau' (Get-NetAdapter -Physical | ForEach-Object {
        [pscustomobject]@{
            'Nom'     = $_.Name
            'Modèle'  = $_.InterfaceDescription
            'État'    = $(if ($_.Status -eq 'Up') { OK 'Connectée' } else { 'Déconnectée' })
            'Vitesse' = $(if ($_.Status -eq 'Up') { $_.LinkSpeed } else { '-' })
            'MAC'     = $_.MacAddress
        }
    })
    $conf = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
    # Une box branchée ne veut pas dire qu'internet marche : on demande à Windows
    $internet = @(Get-NetConnectionProfile | Where-Object { "$($_.IPv4Connectivity)" -eq 'Internet' -or "$($_.IPv6Connectivity)" -eq 'Internet' }).Count -gt 0
    $wifi = netsh wlan show interfaces 2>$null
    $ssid = ($wifi | Where-Object { $_ -match '^\s*SSID\s*:' } | Select-Object -First 1) -replace '^\s*SSID\s*:\s*', ''
    $signal = ($wifi | Where-Object { $_ -match '^\s*Signal\s*:' } | Select-Object -First 1) -replace '^\s*Signal\s*:\s*', ''
    KVB $P_Net 'Connexion active' ([ordered]@{
        'Connecté à internet' = $(if ($internet) { OK 'Oui' } elseif ($conf) { Warn 'Box trouvée, mais pas d''internet' } else { Warn 'Non' })
        'Carte utilisée'      = Txt $conf.InterfaceAlias
        'Adresse IP'          = Txt ($conf.IPv4Address | Select-Object -First 1).IPAddress
        'Passerelle (box)'    = Txt ($conf.IPv4DefaultGateway | Select-Object -First 1).NextHop
        'DNS'                 = Txt (($conf.DNSServer | Where-Object { $_.AddressFamily -eq 2 }).ServerAddresses -join ', ')
        'Wi-Fi (réseau)'      = Txt $ssid
        'Signal Wi-Fi'        = $(if ($signal) { PctBon ($signal -replace '[^\d]', '') $signal } else { '-' })
    })

    # ---------------- Batterie
    Statut 'Analyse de la batterie…'
    $bat = Get-CimInstance Win32_Battery | Select-Object -First 1
    if ($bat) {
        $design = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData | Select-Object -First 1).DesignedCapacity
        $plein  = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity | Select-Object -First 1).FullChargedCapacity
        $cycles = (Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount | Select-Object -First 1).CycleCount
        $sante = '-'
        if ($design -and $plein) {
            $p = [math]::Min(100, $plein / $design * 100)
            $sante = PctBon $p ('{0:N0} % de la capacité d''origine' -f $p)
            if ($p -lt 60) { Alerte 'orange' ('Batterie usée : {0:N0} % de sa capacité d''origine.' -f $p) }
        }
        KVB $P_Bat 'Batterie' ([ordered]@{
            'Charge actuelle'      = PctBon $bat.EstimatedChargeRemaining "$($bat.EstimatedChargeRemaining) %"
            'État'                 = $(switch ($bat.BatteryStatus) { 1 { 'Sur batterie' } 2 { 'Branché au secteur' } 3 { 'Chargée' } 6 { 'En charge' } default { 'Branché / inconnu' } })
            'Santé (usure)'        = $sante
            'Capacité d''origine'  = $(if ($design) { '{0:N0} mWh' -f $design } else { '-' })
            'Capacité actuelle'    = $(if ($plein) { '{0:N0} mWh' -f $plein } else { '-' })
            'Cycles de charge'     = $(if ($cycles) { $cycles } else { '-' })
            'Modèle'               = Txt $bat.Name
        })
    } else {
        TxtB $P_Bat 'Batterie' 'Aucune batterie détectée (PC fixe).'
    }

    # ---------------- Périphériques
    Statut 'Analyse des périphériques…'
    $pnp = @(Get-CimInstance Win32_PnPEntity)
    $pbs = $pnp | Where-Object { $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 } | ForEach-Object {
        [pscustomobject]@{ 'Périphérique' = Txt $_.Name; 'Problème' = Bad "Code $($_.ConfigManagerErrorCode)"; 'Catégorie' = Txt $_.PNPClass }
    }
    if (@($pbs).Count) { Alerte 'orange' "$(@($pbs).Count) périphérique(s) avec un problème de pilote (voir Périphériques)." }
    if (@($pbs).Count) { TabB $P_Peri 'Périphériques en erreur' $pbs } else { TxtB $P_Peri 'Périphériques en erreur' (OK 'Aucun problème de pilote.') }
    TabB $P_Peri 'Audio' (Get-CimInstance Win32_SoundDevice | ForEach-Object { [pscustomobject]@{ 'Appareil' = $_.Name; 'Marque' = Txt $_.Manufacturer; 'État' = $(if ($_.Status -eq 'OK') { OK 'OK' } else { Warn $_.Status }) } })
    $saisie = @(Get-CimInstance Win32_Keyboard | ForEach-Object { [pscustomobject]@{ 'Type' = 'Clavier'; 'Appareil' = $_.Name; 'Détail' = Txt $_.Description } }) +
              @(Get-CimInstance Win32_PointingDevice | ForEach-Object { [pscustomobject]@{ 'Type' = 'Souris / pavé tactile'; 'Appareil' = $_.Name; 'Détail' = Txt $_.Manufacturer } })
    TabB $P_Peri 'Clavier et souris' $saisie
    $cam = $pnp | Where-Object { $_.PNPClass -in 'Camera', 'Image' -and $_.Present } | ForEach-Object { [pscustomobject]@{ 'Caméra' = $_.Name; 'Marque' = Txt $_.Manufacturer } }
    TabB $P_Peri 'Caméras' $cam
    $bt = $pnp | Where-Object { $_.PNPClass -eq 'Bluetooth' -and $_.Present -and $_.Name -notmatch 'Enumerator|RFCOMM|LE Generic|Service|Protocol|Transport|Microsoft' } | ForEach-Object { [pscustomobject]@{ 'Bluetooth' = $_.Name } }
    TabB $P_Peri 'Bluetooth' $bt
    $usb = $pnp | Where-Object { $_.PNPDeviceID -like 'USB\VID*' -and $_.Present -and $_.Name -notmatch 'Composite|Root Hub|Concentrateur' } |
        Sort-Object Name -Unique | ForEach-Object { [pscustomobject]@{ 'Appareil USB' = $_.Name; 'Catégorie' = Txt $_.PNPClass; 'Marque' = Txt $_.Manufacturer } }
    TabB $P_Peri 'Appareils USB branchés' $usb

    # ---------------- Sécurité & santé
    Statut 'Analyse de la sécurité et des plantages…'
    $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" | Select-Object -First 1
    $activ = '-'
    if ($lic) { if ($lic.LicenseStatus -eq 1) { $activ = OK 'Activé' } else { $activ = Bad 'Non activé'; Alerte 'orange' 'Windows n''est pas activé.' } }
    $av = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct)
    $fw = @(Get-NetFirewallProfile | Where-Object { $_.Enabled })
    $tpm = Get-Tpm
    $tpmVer = (Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm).SpecVersion
    $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive
    if (-not $av.Count) { Alerte 'rouge' 'Aucun antivirus détecté.' }
    KVB $P_Sec 'Sécurité' ([ordered]@{
        'Windows'          = "$($os.Caption) ($($os.OSArchitecture)) - build $($os.BuildNumber)"
        'Activation'       = $activ
        'Antivirus'        = $(if ($av.Count) { OK (($av.displayName | Select-Object -Unique) -join ', ') } else { Bad 'Aucun' })
        'Pare-feu'         = $(if ($fw.Count -eq 3) { OK 'Activé' } elseif ($fw.Count) { Warn "Partiel ($($fw.Count)/3 profils)" } else { Bad 'Désactivé' })
        'Puce TPM'         = $(if ($tpm.TpmPresent) { OK ("Présente" + $(if ($tpmVer) { " (v$(($tpmVer -split ',')[0].Trim()))" })) } else { Warn 'Absente / désactivée' })
        'Secure Boot'      = $(if ($secure) { OK 'Activé' } elseif ($secure -eq $false) { Warn 'Désactivé' } else { '-' })
        'BitLocker (C:)'   = $(if ($bl.ProtectionStatus -eq 'On') { OK 'Disque chiffré' } elseif ($bl) { 'Non chiffré' } else { '-' })
    })
    $depuis7  = (Get-Date).AddDays(-7)
    $depuis30 = (Get-Date).AddDays(-30)
    $erreurs  = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = $depuis7 } -MaxEvents 1000)
    $crashs   = @(Grouper-Plantages (Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $depuis30; Id = 41, 6008, 1001 } |
                  Where-Object { $_.Id -in 41, 6008 -or $_.ProviderName -match 'WER-SystemErrorReporting|BugCheck' }))
    if ($crashs.Count -ge 3) { Alerte 'orange' "$($crashs.Count) arrêts brutaux / écrans bleus sur les 30 derniers jours." }
    $derniereMaj = Get-HotFix | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($derniereMaj -and $derniereMaj.InstalledOn -lt (Get-Date).AddDays(-60)) { Alerte 'orange' 'Aucune mise à jour Windows depuis plus de 2 mois.' }
    KVB $P_Sec 'Santé de Windows' ([ordered]@{
        'Allumé depuis'                 = '{0} j {1} h {2} min' -f $uptime.Days, $uptime.Hours, $uptime.Minutes
        'Installé le'                   = $os.InstallDate.ToString('dd/MM/yyyy')
        'Dernière mise à jour'          = $(if ($derniereMaj) { $derniereMaj.InstalledOn.ToString('dd/MM/yyyy') + " ($($derniereMaj.HotFixID))" } else { '-' })
        'Plantages / écrans bleus (30 j)' = $(if ($crashs.Count -ge 3) { Warn $crashs.Count } elseif ($crashs.Count) { $crashs.Count } else { OK '0' })
        'Erreurs système (7 j)'         = $erreurs.Count
    })
    $sat = Get-CimInstance Win32_WinSAT
    if ($sat -and $sat.CPUScore -gt 0) {
        KVB $P_Sec 'Score de performance Windows (sur 9,9)' ([ordered]@{
            'Processeur'     = PctBon ($sat.CPUScore / 9.9 * 100) ('{0:N1}' -f $sat.CPUScore)
            'Mémoire'        = PctBon ($sat.MemoryScore / 9.9 * 100) ('{0:N1}' -f $sat.MemoryScore)
            'Graphisme'      = PctBon ($sat.GraphicsScore / 9.9 * 100) ('{0:N1}' -f $sat.GraphicsScore)
            'Disque'         = PctBon ($sat.DiskScore / 9.9 * 100) ('{0:N1}' -f $sat.DiskScore)
        })
    }
    TabB $P_Sec 'Plantages récents' ($crashs | Select-Object -First 15 | ForEach-Object {
        [pscustomobject]@{ 'Date' = $_.Date.ToString('dd/MM/yyyy HH:mm'); 'Type' = $_.Type }
    })
    TabB $P_Sec 'Erreurs les plus fréquentes (7 jours)' ($erreurs | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object {
        [pscustomobject]@{ 'Source' = $_.Name; 'Nombre' = $_.Count; 'Dernier message' = ((($_.Group | Select-Object -First 1).Message -split "`n")[0]) }
    })

    # ---------------- Logiciels
    Statut 'Liste des logiciels installés…'
    $logiciels = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' |
        Where-Object { $_.DisplayName -and -not $_.SystemComponent } | Sort-Object DisplayName -Unique)
    $demarrage = @(Get-CimInstance Win32_StartupCommand)
    TxtB $P_Log 'Résumé' "$($logiciels.Count) logiciels installés · $($demarrage.Count) programmes lancés au démarrage de Windows"
    TabB $P_Log 'Programmes au démarrage' ($demarrage | ForEach-Object { [pscustomobject]@{ 'Programme' = $_.Name; 'Commande' = $_.Command } })
    TabB $P_Log 'Logiciels installés' ($logiciels | ForEach-Object { [pscustomobject]@{ 'Logiciel' = $_.DisplayName; 'Version' = Txt $_.DisplayVersion; 'Éditeur' = Txt $_.Publisher } })

    # ---------------- Checklist automatique (coches)
    $dBad   = @(Get-PhysicalDisk | Where-Object { $_.HealthStatus -ne 'Healthy' })
    $smartA = @($script:Alertes | Where-Object { $_.Msg -match 'SMART|PANNE' })
    $cLib   = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $freePct = if ($cLib.Size) { $cLib.FreeSpace / $cLib.Size * 100 } else { 0 }
    $checks = @(
        Ligne-Etat 'Windows activé' $(if (-not $lic) {'Info'} elseif ($lic.LicenseStatus -eq 1) {'OK'} else {'Bad'}) $(if (-not $lic) {'Impossible à vérifier'} elseif ($lic.LicenseStatus -eq 1) {'Oui'} else {'Non'})
        Ligne-Etat 'Antivirus' $(if ($av.Count) {'OK'} else {'Bad'}) $(if ($av.Count) {(($av.displayName | Select-Object -Unique) -join ', ')} else {'Aucun détecté'})
        Ligne-Etat 'Pare-feu' $(if ($fw.Count -eq 3) {'OK'} elseif ($fw.Count) {'Warn'} else {'Bad'}) "$($fw.Count)/3 profils actifs"
        Ligne-Etat 'Santé des disques' $(if (-not $dBad.Count) {'OK'} elseif (@($dBad | Where-Object { $_.HealthStatus -eq 'Unhealthy' }).Count) {'Bad'} else {'Warn'}) $(if (-not $dBad.Count) {'Bonne sur tous les disques'} else {"$($dBad.Count) disque(s) à surveiller"})
        Ligne-Etat 'Prédiction de panne (SMART)' $(if ($smartA.Count) {'Bad'} else {'OK'}) $(if ($smartA.Count) {'Panne annoncée, sauvegarde tes fichiers'} else {'Aucune panne annoncée'})
        Ligne-Etat 'Mémoire RAM' $(if ($pctRam -ge 90) {'Warn'} else {'OK'}) ('{0:N0} % utilisée' -f $pctRam)
        Ligne-Etat 'Espace libre (Windows)' $(if ($freePct -lt 10) {'Bad'} elseif ($freePct -lt 20) {'Warn'} else {'OK'}) ('{0:N0} % libre sur {1}' -f $freePct, $env:SystemDrive)
        Ligne-Etat 'Pilotes' $(if (@($pbs).Count) {'Warn'} else {'OK'}) $(if (@($pbs).Count) {"$(@($pbs).Count) en erreur"} else {'Aucun problème'})
        Ligne-Etat 'Plantages (30 jours)' $(if ($crashs.Count -ge 3) {'Warn'} elseif ($crashs.Count) {'Info'} else {'OK'}) "$($crashs.Count) relevé(s)"
        Ligne-Etat 'Mises à jour Windows' $(if ($derniereMaj -and $derniereMaj.InstalledOn -ge (Get-Date).AddDays(-60)) {'OK'} else {'Warn'}) $(if ($derniereMaj) {'Dernière le ' + $derniereMaj.InstalledOn.ToString('dd/MM/yyyy')} else {'Inconnue'})
        Ligne-Etat 'Wi-Fi / réseau' $(if ($internet) {'OK'} else {'Warn'}) $(if ($internet) {'Connecté à internet'} elseif ($conf) {'Box trouvée, mais pas d''internet'} else {'Pas de connexion détectée'})
    )
    if (Get-CimInstance Win32_Battery) {
        $batA = @($script:Alertes | Where-Object { $_.Msg -match 'Batterie usée' })
        $checks += Ligne-Etat 'Batterie' $(if ($batA.Count) {'Warn'} else {'OK'}) $(if ($batA.Count) {'Usée, voir la page Batterie'} else {'État correct'})
    }
    TabB $P_Check 'Contrôles automatiques' $checks

    # ---------------- Vue d'ensemble
    KVB $P_Accueil 'Ce PC' ([ordered]@{
        'Nom'           = $env:COMPUTERNAME
        'Marque / modèle' = "$($cs.Manufacturer) $($cs.Model)"
        'Type'          = $(if ($portable) { 'PC portable' } else { 'PC fixe' })
        'Windows'       = "$($os.Caption) - $activ"
        'Allumé depuis' = '{0} j {1} h {2} min' -f $uptime.Days, $uptime.Hours, $uptime.Minutes
    })
    KVB $P_Accueil 'Composants' ([ordered]@{
        'Processeur'       = ($cpus | ForEach-Object { "$($_.Name.Trim()) ($($_.NumberOfCores) cœurs / $($_.NumberOfLogicalProcessors) threads)" }) -join ' + '
        'Mémoire RAM'      = "$(Taille $totalRam) $typeRam$(if ($vitRam) { " à $vitRam MT/s" }) ($($barrettes.Count) barrette(s))"
        'Carte graphique'  = ($gpus | ForEach-Object { "$($_.Name)$(if ($vram[$_.Name]) { " ($(Taille $vram[$_.Name]))" })" }) -join ' + '
        'Stockage'         = $disquesResume -join ' + '
        'Carte mère'       = "$($mb.Manufacturer) $($mb.Product)"
        'Écran(s)'         = (@($ecrans) | ForEach-Object { "$($_.Marque) $($_.Modèle) $($_.Taille)" }) -join ' + '
        'Batterie'         = $(if ($bat) { 'Oui' } else { 'Non' })
    })
    Suivre-Evolution @{
        Batterie = $(if ($design -and $plein) { [math]::Min(100, $plein / $design * 100) } else { $null }); Libre = $freePct
        Usure = @($usures); Plantages = $crashs.Count; Alertes = $script:Alertes.Count
    } "$($bios.SerialNumber)|$($mb.SerialNumber)|$env:COMPUTERNAME"
}

# =====================================================================
#  CAPTEURS EN DIRECT (LibreHardwareMonitor)
# =====================================================================
$script:PC = $null
$script:Capt = New-Object System.Collections.ArrayList
$script:ErreurLHM = ''

function Trouver-LibLHM { Get-ChildItem $DossLHM -Recurse -Filter 'LibreHardwareMonitorLib.dll' | Select-Object -First 1 }

# ---------- Pilote PawnIO (accès aux puces de la carte mère : ventilateurs, température CPU)
function PawnIO-Installe {
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
        Where-Object { $_.DisplayName -like 'PawnIO*' }
    [bool]$reg -or [bool](Get-Service -Name 'PawnIO')
}
function Installer-PawnIO {
    Statut 'Installation du pilote PawnIO (accès aux ventilateurs)…'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    # L'installateur est gardé sur la clé : les PC suivants n'ont pas besoin d'internet
    $exe = Join-Path $DossLHM 'PawnIO_setup.exe'
    if (-not (Test-Path $exe)) {
        try { Invoke-WebRequest 'https://github.com/namazso/PawnIO.Setup/releases/latest/download/PawnIO_setup.exe' -OutFile $exe -UseBasicParsing -ErrorAction Stop }
        catch { Remove-Item $exe -Force }
    }
    if (Test-Path $exe) {
        # Ce programme s'exécute en administrateur : on refuse un fichier abîmé ou modifié
        $sig = Get-AuthenticodeSignature $exe
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'namazso') {
            Remove-Item $exe -Force
            throw "La signature de l'installateur PawnIO n'est pas valide ($($sig.Status)). Rien n'a été installé."
        }
        Unblock-File $exe
        Start-Process $exe -ArgumentList '-install', '-silent' -Wait
    } elseif (Get-Command winget) {
        Start-Process 'winget' -ArgumentList 'install -e --id namazso.PawnIO --silent --accept-package-agreements --accept-source-agreements' -Wait -WindowStyle Hidden
    }
    if (-not (PawnIO-Installe)) { throw 'Le pilote PawnIO n''a pas pu être installé (pas d''internet ?).' }
}

# ---------- Autres sources de vitesse ventilateur (BIOS des PC portables HP / Dell)
$script:FansWmi = @{}
$script:PollWmi = $false
function Lire-FansWmi {
    $res = @()
    foreach ($f in Get-CimInstance -Namespace root\HP\InstrumentedBIOS -ClassName HP_BIOSNumericSensor | Where-Object { $_.Name -match 'Fan|Ventil' -or $_.SensorType -eq 5 }) {
        $res += [pscustomobject]@{ Src = 'BIOS HP'; Nom = $f.Name; Val = [double]$f.CurrentReading }
    }
    foreach ($f in Get-CimInstance -Namespace root\dcim\sysman -ClassName DCIM_NumericSensor | Where-Object { $_.SensorType -eq 5 }) {
        $res += [pscustomobject]@{ Src = 'BIOS Dell'; Nom = $f.ElementName; Val = [double]$f.CurrentReading }
    }
    foreach ($r in $res) {
        $id = "$($r.Src)/$($r.Nom)"
        if (-not $script:FansWmi.ContainsKey($id)) {
            $script:FansWmi[$id] = [pscustomobject]@{ Hw = $r.Src; HwType = 'Wmi'
                S = [pscustomobject]@{ Name = $r.Nom; Identifier = $id; Value = $r.Val; Min = $r.Val; Max = $r.Val; SensorType = 'Fan' } }
        } else {
            $s = $script:FansWmi[$id].S; $s.Value = $r.Val
            if ($r.Val -lt $s.Min) { $s.Min = $r.Val }; if ($r.Val -gt $s.Max) { $s.Max = $r.Val }
        }
    }
}

# ---------- Ventilateurs lus par HWiNFO (option « Reporting to Gadget », même méthode que l'extension HWiNFO de FanControl)
function Lire-FansHWiNFO {
    $cle = Get-Item 'HKLM:\SOFTWARE\HWiNFO64\VSB'
    if (-not $cle) { $cle = Get-Item 'HKLM:\SOFTWARE\HWiNFO32\VSB' }
    if (-not $cle) { return 0 }
    $nb = 0
    foreach ($nomVal in $cle.GetValueNames() | Where-Object { $_ -match '^Sensor(\d+)$' }) {
        $i = $nomVal -replace '^Sensor', ''
        $aff = [string]$cle.GetValue("Value$i")
        $unite = (($aff -split ' ') | Select-Object -Skip 1 -First 1)
        if ("$unite".ToUpper() -ne 'RPM') { continue }
        $raw = [string]$cle.GetValue("ValueRaw$i")
        $v = 0.0
        if (-not [double]::TryParse($raw, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) {
            if (-not [double]::TryParse(($raw -replace ',', '.'), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { continue }
        }
        $src = "HWiNFO - $($cle.GetValue("Sensor$i"))"
        $nom = [string]$cle.GetValue("Label$i")
        $id = "$src/$nom"
        if (-not $script:FansWmi.ContainsKey($id)) {
            $script:FansWmi[$id] = [pscustomobject]@{ Hw = $src; HwType = 'HWiNFO'
                S = [pscustomobject]@{ Name = $nom; Identifier = $id; Value = $v; Min = $v; Max = $v; SensorType = 'Fan' } }
        } else {
            $s = $script:FansWmi[$id].S; $s.Value = $v
            if ($v -lt $s.Min) { $s.Min = $v }; if ($v -gt $s.Max) { $s.Max = $v }
        }
        $nb++
    }
    $nb
}

# ---------- Contrôle manuel des ventilateurs (même moteur que FanControl : LibreHardwareMonitor)
$script:ControlesManuels = @{}
$script:MsgSecurite = ''
function Restaurer-Ventilos {
    foreach ($k in @($script:ControlesManuels.Keys)) {
        try { $script:ControlesManuels[$k].SetDefault() } catch { }
    }
    $script:ControlesManuels.Clear()
}
function Regler-Ventilo($tag, [double]$valeur) {
    # Sans température du processeur, la sécurité ne peut pas fonctionner : pas de réglage manuel
    if ($null -eq (Temp-Cpu)) {
        $tag.Lbl.Text = T 'bloqué : température CPU non lue'; $tag.Lbl.Foreground = $C.orange
        return
    }
    try {
        $tag.Ctrl.SetSoftware([float]$valeur)
        $script:ControlesManuels[$tag.Id] = $tag.Ctrl
        $tag.Lbl.Text = T ('{0:N0} % (manuel)' -f $valeur)
        $tag.Lbl.Foreground = $(if ($valeur -lt 30) { $C.orange } else { $C.acc })
    } catch {
        $tag.Lbl.Text = T 'refusé par le matériel'
        $tag.Lbl.Foreground = $C.rouge
    }
}
# Sécurité : si ça chauffe trop pendant un réglage manuel, tout repasse en automatique
function Verif-Securite {
    if (-not $script:ControlesManuels.Count) { return }
    $tc = Temp-Cpu; $tg = Temp-Gpu
    if ($null -eq $tc) {
        Restaurer-Ventilos
        $script:MsgSecurite = '⛔ Sécurité : la température du processeur n''est plus lue. Tous les ventilateurs sont repassés en automatique.'
        Statut $script:MsgSecurite
        if ($Menu.SelectedItem -eq $P_Live) { Afficher-Page $P_Live }
        return
    }
    if (($null -ne $tc -and $tc -ge 90) -or ($null -ne $tg -and $tg -ge 88)) {
        Restaurer-Ventilos
        $script:MsgSecurite = "⛔ Sécurité : température trop haute ($(if ($null -ne $tc) { '{0:N0} °C CPU' -f $tc }) $(if ($null -ne $tg) { '{0:N0} °C GPU' -f $tg })). Tous les ventilateurs sont repassés en automatique."
        Statut $script:MsgSecurite
        if ($Menu.SelectedItem -eq $P_Live) { Afficher-Page $P_Live }
    }
}

function Relancer-Appli {
    Start-Process 'powershell.exe' -ArgumentList "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    $win.Close()
}
# ---------- Tout activer d'un coup (module + pilote)
function Activer-Capteurs {
    $relancer = $false
    if (-not (Trouver-LibLHM)) { Installer-ModuleCapteurs }
    if (-not (PawnIO-Installe)) {
        Installer-PawnIO
        if ($script:PC) { $relancer = $true }   # le module était déjà chargé sans le pilote : il faut redémarrer l'appli
    }
    if ($relancer) { Relancer-Appli; return }
    Statut 'Chargement des capteurs…'
    Init-Capteurs
}

function Init-Capteurs {
    Restaurer-Ventilos
    if ($script:PC) { try { $script:PC.Close() } catch {}; $script:PC = $null }
    $lib = Trouver-LibLHM
    if (-not $lib) { return }
    try {
        $global:DiagLibDir = $lib.DirectoryName
        Get-ChildItem $global:DiagLibDir -File | Unblock-File
        if (-not $global:DiagResolver) {
            $global:DiagResolver = [System.ResolveEventHandler] {
                param($s, $e)
                $n = (New-Object System.Reflection.AssemblyName($e.Name)).Name
                $f = Join-Path $global:DiagLibDir "$n.dll"
                if (Test-Path $f) { return [System.Reflection.Assembly]::LoadFrom($f) }
                return $null
            }
            [AppDomain]::CurrentDomain.add_AssemblyResolve($global:DiagResolver)
        }
        [void][System.Reflection.Assembly]::LoadFrom($lib.FullName)
        $pc = New-Object LibreHardwareMonitor.Hardware.Computer
        $pc.IsCpuEnabled = $true; $pc.IsGpuEnabled = $true; $pc.IsMemoryEnabled = $true
        $pc.IsMotherboardEnabled = $true; $pc.IsControllerEnabled = $true
        # Disques non lus en direct (lecture lente qui ferait saccader l'interface) : leur température est déjà dans « Stockage »
        $pc.IsStorageEnabled = $false
        $pc.Open()
        $script:PC = $pc
        Lire-Capteurs -Update | Out-Null
        Start-Sleep -Milliseconds 600
        Lire-Capteurs -Update | Out-Null
    } catch {
        $script:ErreurLHM = $_.Exception.Message
        Add-Content $FichierLog "$(Get-Date) LHM : $($_.Exception | Out-String)"
    }
}

function Lire-Capteurs([switch]$Update) {
    $l = New-Object System.Collections.ArrayList
    if ($script:PC) {
        foreach ($hw in $script:PC.Hardware) {
            if ($Update) { $hw.Update(); foreach ($sh in $hw.SubHardware) { $sh.Update() } }
            foreach ($s in $hw.Sensors) { [void]$l.Add([pscustomobject]@{ Hw = $hw.Name; HwType = [string]$hw.HardwareType; S = $s }) }
            foreach ($sh in $hw.SubHardware) {
                foreach ($s in $sh.Sensors) { [void]$l.Add([pscustomobject]@{ Hw = $sh.Name; HwType = [string]$sh.HardwareType; S = $s }) }
            }
        }
    }
    $script:Capt = $l
    , $l
}

function Capteurs($type) {
    $l = @($script:Capt | Where-Object { [string]$_.S.SensorType -eq $type -and $null -ne $_.S.Value })
    if ($type -eq 'Fan' -and $script:FansWmi.Count) { $l += @($script:FansWmi.Values) }
    $l
}

function Temp-Cpu {
    $t = @(Capteurs 'Temperature' | Where-Object { $_.HwType -eq 'Cpu' })
    $p = $t | Where-Object { $_.S.Name -match 'Package|Tctl|Tdie|Average' } | Select-Object -First 1
    if ($p) { return [double]$p.S.Value }
    if ($t.Count) { return ($t | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum }
    $null
}
function Temp-Gpu {
    $t = @(Capteurs 'Temperature' | Where-Object { $_.HwType -like 'Gpu*' })
    $p = $t | Where-Object { $_.S.Name -match 'Core' } | Select-Object -First 1
    if ($p) { return [double]$p.S.Value }
    if ($t.Count) { return [double]$t[0].S.Value }
    $null
}
function Charge-Cpu {
    $c = Capteurs 'Load' | Where-Object { $_.HwType -eq 'Cpu' -and $_.S.Name -match 'Total' } | Select-Object -First 1
    if ($c) { return [double]$c.S.Value }
    [double](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
}

function Format-Capteur($type, $v) {
    switch ($type) {
        'Temperature' { '{0:N0} °C' -f $v }
        'Fan'         { '{0:N0} tr/min' -f $v }
        'Load'        { '{0:N0} %' -f $v }
        'Control'     { '{0:N0} %' -f $v }
        'Level'       { '{0:N0} %' -f $v }
        'Clock'       { if ($v -ge 1000) { '{0:N2} GHz' -f ($v / 1000) } else { '{0:N0} MHz' -f $v } }
        'Voltage'     { '{0:N3} V' -f $v }
        'Power'       { '{0:N1} W' -f $v }
        'Data'        { '{0:N1} Go' -f $v }
        'SmallData'   { '{0:N0} Mo' -f $v }
        default       { '{0:N1}' -f $v }
    }
}

function Installer-ModuleCapteurs {
    Statut 'Téléchargement du module capteurs (LibreHardwareMonitor)…'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $rel = Invoke-RestMethod 'https://api.github.com/repos/LibreHardwareMonitor/LibreHardwareMonitor/releases/latest' -Headers @{ 'User-Agent' = 'DiagnosticPC' } -ErrorAction Stop
    $zips = @($rel.assets | Where-Object { $_.name -like '*.zip' })
    # Version .NET Framework (compatible PowerShell 5.1) : "LibreHardwareMonitor.zip", pas la version ".NET.10"
    $asset = $zips | Where-Object { $_.name -eq 'LibreHardwareMonitor.zip' } | Select-Object -First 1
    if (-not $asset) { $asset = $zips | Where-Object { $_.name -match 'net4' } | Select-Object -First 1 }
    if (-not $asset) { $asset = $zips | Where-Object { $_.name -notmatch '\.NET\.\d|net[5-9]|net1\d|HardwareMonitorLib' } | Select-Object -First 1 }
    if (-not $asset) { throw 'Version compatible introuvable sur GitHub.' }
    $tmp = Join-Path $env:TEMP $asset.name
    Invoke-WebRequest $asset.browser_download_url -OutFile $tmp -UseBasicParsing -ErrorAction Stop
    Statut 'Installation du module sur la clé…'
    Expand-Archive $tmp -DestinationPath $DossLHM -Force -ErrorAction Stop
    Remove-Item $tmp -Force
    Get-ChildItem $DossLHM -Recurse -File | Unblock-File
    Statut "Module capteurs installé ($($rel.tag_name))."
}

# =====================================================================
#  INTERFACE (WPF)
# =====================================================================
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Diagnostic PC 10.0" Width="1250" Height="800" MinWidth="950" MinHeight="600"
        Background="{DynamicResource fond}" WindowStartupLocation="CenterScreen" FontFamily="Segoe UI">
  <Window.Resources>
    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource doux}"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" Background="Transparent" CornerRadius="8" Padding="12,7" Margin="10,1">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource survol}"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource choisi}"/><Setter Property="Foreground" Value="{DynamicResource txt}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb"><Border Background="{DynamicResource doux}" Opacity="0.5" CornerRadius="4" Margin="1,0"/></ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Act" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource txt}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Margin" Value="0,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{DynamicResource btn}" BorderBrush="{DynamicResource bord}" BorderThickness="1" CornerRadius="8" Padding="14,9">
              <ContentPresenter HorizontalAlignment="Left"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource survol}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Prim" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource surPrim}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Margin" Value="0,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{DynamicResource prim}" CornerRadius="8" Padding="14,9">
              <ContentPresenter HorizontalAlignment="Left"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Grid x:Name="Racine" Background="{DynamicResource fond}">
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="260"/>
      <ColumnDefinition/>
    </Grid.ColumnDefinitions>
    <Border Background="{DynamicResource panneau}" BorderBrush="{DynamicResource bord}" BorderThickness="0,0,1,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="22,24,20,18">
          <TextBlock x:Name="TxtMarque" Text="🔍 Diagnostic PC" Foreground="{DynamicResource txt}" FontSize="21" FontWeight="Bold"/>
          <TextBlock x:Name="TxtPc" Foreground="{DynamicResource doux}" FontSize="12" Margin="0,5,0,0" TextWrapping="Wrap"/>
        </StackPanel>
        <StackPanel DockPanel.Dock="Bottom" Margin="14,8,14,16">
          <Button x:Name="BtnExport" Style="{StaticResource Prim}" Content="📄  Exporter le rapport"/>
          <Button x:Name="BtnCopier" Style="{StaticResource Act}" Content="📋  Copier le résumé"/>
          <Button x:Name="BtnRescan" Style="{StaticResource Act}" Content="🔄  Relancer l'analyse"/>
          <Button x:Name="BtnRam" Style="{StaticResource Act}" Content="🧪  Test complet de la RAM"/>
        </StackPanel>
        <ListBox x:Name="Menu" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
      </DockPanel>
    </Border>
    <Grid Grid.Column="1">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <TextBlock x:Name="TxtTitre" Foreground="{DynamicResource txt}" FontSize="26" FontWeight="SemiBold" Margin="32,24,32,16"/>
      <ScrollViewer x:Name="Zone" Grid.Row="1" VerticalScrollBarVisibility="Auto">
        <StackPanel x:Name="Contenu" Margin="32,0,32,28"/>
      </ScrollViewer>
      <Border Grid.Row="2" Background="{DynamicResource panneau}" BorderBrush="{DynamicResource bord}" BorderThickness="0,1,0,0" Padding="32,8">
        <TextBlock x:Name="TxtStatut" Foreground="{DynamicResource doux}" FontSize="12"/>
      </Border>
    </Grid>
  </Grid>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$Menu = $win.FindName('Menu'); $Contenu = $win.FindName('Contenu'); $Zone = $win.FindName('Zone')
$TxtTitre = $win.FindName('TxtTitre'); $TxtStatut = $win.FindName('TxtStatut'); $TxtPc = $win.FindName('TxtPc')
$BtnExport = $win.FindName('BtnExport'); $BtnRescan = $win.FindName('BtnRescan'); $BtnRam = $win.FindName('BtnRam'); $BtnCopier = $win.FindName('BtnCopier')
foreach ($bt in $BtnExport, $BtnCopier, $BtnRescan, $BtnRam) { $bt.Content = T $bt.Content }
$win.Title = "$(T 'Diagnostic PC') $Version"; $win.FindName('TxtMarque').Text = "🔍 $(T 'Diagnostic PC')"

$Conv = New-Object System.Windows.Media.BrushConverter
function Br($hex) { $Conv.ConvertFromString($hex) }
# Charte : noir et blanc. Bleu ou violet au choix, seulement sur les boutons et la courbe.
$C = @{}
function Appliquer-Theme {
    $clair = $script:Reglages.Theme -eq 'clair'
    if ($script:Reglages.Theme -eq 'pc') { $clair = (Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize').AppsUseLightTheme -eq 1 }
    $pal = if ($clair) {
        @{ fond = '#FFFFFF'; panneau = '#FAFAFA'; carte = '#FFFFFF'; bord = '#E4E4E7'; txt = '#09090B'; doux = '#52525B'; btn = '#FFFFFF'; survol = '#F4F4F5'; choisi = '#E4E4E7'; fondBarre = '#F4F4F5'
           vert = '#15803D'; orange = '#A16207'; rouge = '#B91C1C'; fvert = '#DCFCE7'; forange = '#FEF9C3'; frouge = '#FEE2E2'; fan = '#0F766E' }
    } else {
        @{ fond = '#09090B'; panneau = '#09090B'; carte = '#111113'; bord = '#27272A'; txt = '#FAFAFA'; doux = '#A1A1AA'; btn = '#18181B'; survol = '#1F1F23'; choisi = '#27272A'; fondBarre = '#27272A'
           vert = '#22C55E'; orange = '#EAB308'; rouge = '#EF4444'; fvert = '#052E16'; forange = '#422006'; frouge = '#450A0A'; fan = '#2DD4BF' }
    }
    $pal.prim = switch ($script:Reglages.Couleur) { 'bleu' { '#2563EB' } 'violet' { '#7C3AED' } default { $pal.txt } }
    $pal.surPrim = if ($script:Reglages.Couleur -eq 'noir') { $pal.fond } else { '#FFFFFF' }
    $pal.courbe = switch ($script:Reglages.Couleur) { 'bleu' { '#3B82F6' } 'violet' { '#8B5CF6' } default { $pal.txt } }
    $pal.acc = $pal.txt
    foreach ($nom in $pal.Keys) { $C[$nom] = Br $pal[$nom]; $win.Resources[$nom] = $C[$nom] }
}
function Changer-Reglage($cle, $valeur) {
    $script:Reglages[$cle] = $valeur
    [IO.File]::WriteAllText($FichierReglages, ($script:Reglages | ConvertTo-Json))
    if ($cle -eq 'Langue') { Relancer-Appli; return }
    Appliquer-Theme
    Afficher-Page $Menu.SelectedItem
}
Appliquer-Theme

function Statut($t) {
    $TxtStatut.Text = T $t
    $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::Background)
}

function TB($texte, $taille = 14, $coul = $C.txt, $gras = $false) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = T $texte; $t.FontSize = $taille; $t.Foreground = $coul; $t.TextWrapping = 'Wrap'
    if ($gras) { $t.FontWeight = 'SemiBold' }
    $t
}
function Couleur-Pct($p, [switch]$Inverse) {
    if ($Inverse) { if ($p -le 20) { return $C.rouge } elseif ($p -le 50) { return $C.orange } else { return $C.vert } }
    if ($p -ge 90) { $C.rouge } elseif ($p -ge 75) { $C.orange } else { $C.vert }
}
function Barre($p, $coul, $largeur = 220) {
    $b = New-Object Windows.Controls.ProgressBar
    $b.Minimum = 0; $b.Maximum = 100; $b.Value = [math]::Max(0, [math]::Min(100, $p))
    $b.Width = $largeur; $b.Height = 10; $b.Background = $C.fondBarre; $b.Foreground = $coul; $b.BorderThickness = 0
    $b.VerticalAlignment = 'Center'
    $b
}
function Carte($titre) {
    $b = New-Object Windows.Controls.Border
    $b.Background = $C.carte; $b.BorderBrush = $C.bord; $b.BorderThickness = 1; $b.CornerRadius = 12
    $b.Padding = '20,16'; $b.Margin = '0,0,0,14'
    $sp = New-Object Windows.Controls.StackPanel
    if ($titre) { $h = TB $titre 15 $C.acc $true; $h.Margin = '0,0,0,10'; [void]$sp.Children.Add($h) }
    $b.Child = $sp
    [void]$Contenu.Children.Add($b)
    $sp
}
function Valeur-UI($v) {
    if ($v -is [psobject] -and $v.PSObject.Properties['__pct']) {
        $sp = New-Object Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
        [void]$sp.Children.Add((Barre $v.__pct (Couleur-Pct $v.__pct -Inverse:([bool]$v.Bon))))
        $t = TB $v.Texte 13 $C.txt; $t.Margin = '10,0,0,0'; $t.VerticalAlignment = 'Center'
        [void]$sp.Children.Add($t)
        return $sp
    }
    $s = Txt $v
    $coul = $C.txt
    if ($s.StartsWith('✔')) { $coul = $C.vert } elseif ($s.StartsWith('⚠')) { $coul = $C.orange } elseif ($s.StartsWith('✖')) { $coul = $C.rouge }
    TB $s 13.5 $coul
}
function Rendu-KV($parent, $dict) {
    $g = New-Object Windows.Controls.Grid
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '230'
    $c2 = New-Object Windows.Controls.ColumnDefinition
    $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
    $i = 0
    foreach ($k in $dict.Keys) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $kt = TB $k 13.5 $C.doux; $kt.Margin = '0,5'
        [Windows.Controls.Grid]::SetRow($kt, $i); [void]$g.Children.Add($kt)
        $vt = Valeur-UI $dict[$k]; $vt.Margin = '0,5'
        [Windows.Controls.Grid]::SetRow($vt, $i); [Windows.Controls.Grid]::SetColumn($vt, 1); [void]$g.Children.Add($vt)
        $i++
    }
    [void]$parent.Children.Add($g)
}
function Rendu-Table($parent, $rows) {
    $rows = @($rows)
    if (-not $rows.Count) { [void]$parent.Children.Add((TB 'Rien de détecté.' 13 $C.doux)); return }
    $cols = @($rows[0].PSObject.Properties.Name)
    $g = New-Object Windows.Controls.Grid
    # Attention : PowerShell ne distingue pas $c et $C (les couleurs). Ne jamais nommer une variable $c ici.
    foreach ($nomCol in $cols) { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = '*'; $g.ColumnDefinitions.Add($cd) }
    $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
    for ($j = 0; $j -lt $cols.Count; $j++) {
        $h = TB $cols[$j] 12.5 $C.doux $true; $h.Margin = '0,0,12,6'
        [Windows.Controls.Grid]::SetColumn($h, $j); [void]$g.Children.Add($h)
    }
    $i = 1
    foreach ($r in $rows) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $sep = New-Object Windows.Controls.Border; $sep.BorderBrush = $C.bord; $sep.BorderThickness = '0,1,0,0'
        [Windows.Controls.Grid]::SetRow($sep, $i); [Windows.Controls.Grid]::SetColumnSpan($sep, $cols.Count); [void]$g.Children.Add($sep)
        for ($j = 0; $j -lt $cols.Count; $j++) {
            $v = Valeur-UI $r.($cols[$j]); $v.Margin = '0,6,12,6'
            if ($v -is [Windows.Controls.StackPanel]) { $v.Children[0].Width = 110 }
            [Windows.Controls.Grid]::SetRow($v, $i); [Windows.Controls.Grid]::SetColumn($v, $j); [void]$g.Children.Add($v)
        }
        $i++
    }
    [void]$parent.Children.Add($g)
}
function Bouton($texte, $action, $style = 'Act') {
    $b = New-Object Windows.Controls.Button
    $b.Content = T $texte; $b.Style = $win.FindResource($style); $b.HorizontalAlignment = 'Left'; $b.Margin = '0,10,10,0'
    $b.Add_Click($action)
    $b
}

# ---------- tuiles « en direct »
$script:LiveTuiles = @{}
$script:LiveCapt = @{}
function Tuile($parent, $cle, $titre) {
    $b = New-Object Windows.Controls.Border
    $b.Background = $C.carte; $b.BorderBrush = $C.bord; $b.BorderThickness = 1; $b.CornerRadius = 12
    $b.Padding = '18,14'; $b.Margin = '0,0,14,14'; $b.Width = 215
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((TB $titre 12.5 $C.doux))
    $val = TB '…' 28 $C.txt $true; $val.Margin = '0,4,0,2'
    $sub = TB '' 11.5 $C.doux
    $bar = Barre 0 $C.vert 175; $bar.Margin = '0,8,0,0'; $bar.HorizontalAlignment = 'Left'
    [void]$sp.Children.Add($val); [void]$sp.Children.Add($sub); [void]$sp.Children.Add($bar)
    $b.Child = $sp
    [void]$parent.Children.Add($b)
    $script:LiveTuiles[$cle] = @{ Val = $val; Sub = $sub; Bar = $bar }
}
function Maj-Tuile($cle, $valTxt, $sub, $pct, $coul) {
    $t = $script:LiveTuiles[$cle]; if (-not $t) { return }
    $t.Val.Text = T $valTxt; $t.Sub.Text = T $sub
    $t.Bar.Value = [math]::Max(0, [math]::Min(100, $pct)); $t.Bar.Foreground = $coul; $t.Val.Foreground = $coul
}

function Ligne-Capteur($parent, $x, [switch]$AvecBarre) {
    $g = New-Object Windows.Controls.Grid
    foreach ($w in '2*', '230', '110', '150') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
    $g.Margin = '0,4'
    $n = TB "$($x.S.Name)" 13.5 $C.txt
    $h = TB "   $($x.Hw)" 11.5 $C.doux; $h.VerticalAlignment = 'Center'
    $nsp = New-Object Windows.Controls.StackPanel; $nsp.Orientation = 'Horizontal'; [void]$nsp.Children.Add($n); [void]$nsp.Children.Add($h)
    [void]$g.Children.Add($nsp)
    $bar = $null
    if ($AvecBarre) { $bar = Barre 0 $C.vert 210; [Windows.Controls.Grid]::SetColumn($bar, 1); [void]$g.Children.Add($bar) }
    $v = TB '' 14 $C.txt $true; [Windows.Controls.Grid]::SetColumn($v, 2); $v.TextAlignment = 'Right'; [void]$g.Children.Add($v)
    $mm = TB '' 11.5 $C.doux; [Windows.Controls.Grid]::SetColumn($mm, 3); $mm.TextAlignment = 'Right'; $mm.VerticalAlignment = 'Center'; [void]$g.Children.Add($mm)
    [void]$parent.Children.Add($g)
    $script:LiveCapt[$x.S.Identifier.ToString()] = @{ X = $x; Val = $v; Bar = $bar; MinMax = $mm }
}

function Maj-Live {
    try {
        if ($script:PC) { Lire-Capteurs -Update | Out-Null }
        if ($script:PollWmi) { Lire-FansWmi }
        $nbH = Lire-FansHWiNFO
        if ($nbH -and -not $script:HWiNFOVu) { $script:HWiNFOVu = $true; if ($Menu.SelectedItem -eq $P_Live) { $script:Refresh = $true; Afficher-Page $P_Live; $script:Refresh = $false } }
        Verif-Securite
        if ($script:LiveTuiles.Count) {
            $cpu = Charge-Cpu
            Maj-Tuile 'cpu' ('{0:N0} %' -f $cpu) 'utilisation du processeur' $cpu (Couleur-Pct $cpu)
            $os = Get-CimInstance Win32_OperatingSystem
            $tot = [double]$os.TotalVisibleMemorySize * 1KB; $lib = [double]$os.FreePhysicalMemory * 1KB
            $pr = ($tot - $lib) / $tot * 100
            Maj-Tuile 'ram' ('{0:N0} %' -f $pr) "$(Taille ($tot - $lib)) utilisés sur $(Taille $tot)" $pr (Couleur-Pct $pr)
            $tc = Temp-Cpu
            if ($null -ne $tc) { Maj-Tuile 'tcpu' ('{0:N0} °C' -f $tc) $(if ($tc -ge 90) { 'TROP CHAUD !' } elseif ($tc -ge 80) { 'chaud' } else { 'normal' }) $tc (Couleur-Pct ($tc + 5)) }
            else { Maj-Tuile 'tcpu' '—' 'voir page Ventilos & températures' 0 $C.doux }
            $tg = Temp-Gpu
            if ($null -ne $tg) { Maj-Tuile 'tgpu' ('{0:N0} °C' -f $tg) $(if ($tg -ge 88) { 'TROP CHAUD !' } elseif ($tg -ge 80) { 'chaud' } else { 'normal' }) $tg (Couleur-Pct ($tg + 5)) }
            else { Maj-Tuile 'tgpu' '—' 'non disponible' 0 $C.doux }
            $fans = @(Capteurs 'Fan')
            if ($fans.Count) {
                $max = ($fans | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum
                Maj-Tuile 'fan' ('{0:N0}' -f $max) "tr/min (le plus rapide sur $($fans.Count))" ($max / 50) $C.acc
            } else { Maj-Tuile 'fan' '—' 'non lisible sur ce PC' 0 $C.doux }
        }
        foreach ($k in @($script:LiveCapt.Keys)) {
            $e = $script:LiveCapt[$k]; $s = $e.X.S
            if ($null -eq $s.Value) { $e.Val.Text = '-'; continue }
            $type = [string]$s.SensorType
            $v = [double]$s.Value
            $e.Val.Text = T (Format-Capteur $type $v)
            if ($null -ne $s.Min -and $null -ne $s.Max) { $e.MinMax.Text = "min $(T (Format-Capteur $type $s.Min)) · max $(T (Format-Capteur $type $s.Max))" }
            $coul = $C.txt
            if ($type -eq 'Temperature') { $coul = if ($v -ge 90) { $C.rouge } elseif ($v -ge 75) { $C.orange } else { $C.vert } }
            $e.Val.Foreground = $coul
            if ($e.Bar) {
                $p = switch ($type) { 'Fan' { $m = [math]::Max(3000, [double]$s.Max); $v / $m * 100 } default { $v } }
                $e.Bar.Value = [math]::Max(0, [math]::Min(100, $p))
                $e.Bar.Foreground = $(if ($type -eq 'Temperature') { $coul } elseif ($type -eq 'Fan') { $C.acc } else { Couleur-Pct $v })
            }
        }
        # Historique pour la courbe
        $fansH = @(Capteurs 'Fan')
        $hFan = $null
        if ($fansH.Count) { $hFan = ($fansH | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum }
        [void]$script:Hist.Add(@{ Cpu = (Temp-Cpu); Gpu = (Temp-Gpu); Load = (Charge-Cpu); Fan = $hFan })
        if ($script:Hist.Count -gt 200) { $script:Hist.RemoveAt(0) }
        Dessiner-Courbe
    } catch { }
}

function Dessiner-Courbe {
    if (-not $script:Canvas) { return }
    $cv = $script:Canvas; $cv.Children.Clear()
    $W = $cv.Width; $H = $cv.Height
    foreach ($pct in 0, 25, 50, 75, 100) {
        $ln = New-Object Windows.Shapes.Line
        $yy = $H - ($pct / 100 * $H)
        $ln.X1 = 0; $ln.X2 = $W; $ln.Y1 = $yy; $ln.Y2 = $yy
        $ln.Stroke = $C.bord; $ln.StrokeThickness = 1
        [void]$cv.Children.Add($ln)
    }
    $n = $script:Hist.Count
    if ($n -lt 2) { return }
    $maxFan = 3000
    $mf = ($script:Hist | ForEach-Object { $_.Fan } | Where-Object { $null -ne $_ } | Measure-Object -Maximum).Maximum
    if ($mf -gt $maxFan) { $maxFan = $mf }
    $series = @(
        @{ K = 'Load'; Max = 100;     Coul = $C.doux; Trait = @(2, 2) },
        @{ K = 'Gpu';  Max = 100;     Coul = $C.orange },
        @{ K = 'Fan';  Max = $maxFan; Coul = $C.fan },
        @{ K = 'Cpu';  Max = 100;     Coul = $C.courbe }
    )
    foreach ($s in $series) {
        $pl = New-Object Windows.Shapes.Polyline
        $pl.Stroke = $s.Coul; $pl.StrokeThickness = 2
        foreach ($tr in $s.Trait) { if ($tr) { [void]$pl.StrokeDashArray.Add($tr) } }
        for ($i = 0; $i -lt $n; $i++) {
            $v = $script:Hist[$i][$s.K]
            if ($null -eq $v) { continue }
            $x = $i / ($n - 1) * $W
            $y = $H - ([math]::Min(1, [double]$v / $s.Max)) * $H
            [void]$pl.Points.Add((New-Object Windows.Point -ArgumentList $x, $y))
        }
        [void]$cv.Children.Add($pl)
    }
}

function Aide-HWiNFO($parent) {
    $b = New-Object Windows.Controls.Border
    $b.Background = $C.fondBarre; $b.CornerRadius = 8; $b.Padding = '14,12'; $b.Margin = '0,0,0,12'
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((TB '💡 Dernière chance : HWiNFO' 14 $C.acc $true))
    [void]$sp.Children.Add((TB 'HWiNFO (gratuit) sait lire le contrôleur interne de nombreux portables. S''il voit le ventilateur, l''appli récupère sa vitesse automatiquement :' 13 $C.txt))
    foreach ($l in @(
        '1. Lance HWiNFO64 et choisis « Sensors-only » (capteurs seulement).',
        '2. Si une ligne « Fan » en RPM apparaît : clic droit dessus > « Report value in Gadget » (ou Paramètres > onglet HWiNFO Gadget > « Enable reporting to Gadget », puis coche le ventilateur).',
        '3. Laisse HWiNFO ouvert : la vitesse et la courbe s''affichent ici toutes seules en quelques secondes.',
        'Si HWiNFO ne montre aucune ligne « Fan », la vitesse n''est lisible par aucun logiciel connu sur ce modèle.')) {
        $t = TB $l 12.5 $C.doux; $t.Margin = '0,3,0,0'; [void]$sp.Children.Add($t)
    }
    $exe = Get-ChildItem $Racine -Recurse -Filter 'HWiNFO64.exe' | Select-Object -First 1
    if ($exe) {
        [void]$sp.Children.Add((Bouton '▶  Lancer HWiNFO (présent sur la clé)' { Start-Process (Get-ChildItem $Racine -Recurse -Filter 'HWiNFO64.exe' | Select-Object -First 1).FullName }))
    } else {
        [void]$sp.Children.Add((Bouton '🌐  Télécharger HWiNFO (site officiel)' { Start-Process 'https://www.hwinfo.com/download/' }))
        [void]$sp.Children.Add((TB 'Astuce : prends la version « Portable », dézippe-la dans le dossier HWiNFO de la clé, et l''appli affichera un bouton pour la lancer.' 12 $C.doux))
    }
    $b.Child = $sp
    [void]$parent.Children.Add($b)
}

# Réparer les pilotes : uniquement avec les outils officiels de Windows (Windows Update, Gestionnaire de périphériques).
# L'appli ne télécharge jamais de pilote depuis un site inconnu.
function Actions-Pilotes {
    trap { Add-Content $FichierLog "$(Get-Date) Pilotes : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $sp = Carte '🔧 Réparer les pilotes'
    [void]$sp.Children.Add((TB 'Les pilotes viennent de Windows Update et des fabricants (Intel, AMD, Realtek…). L''appli n''utilise que ces sources officielles.' 13 $C.doux))
    [void]$sp.Children.Add((Bouton '🔍  Ouvrir Windows Update (pilotes optionnels)' {
        try { Start-Process 'ms-settings:windowsupdate-optionalupdates' } catch { }
    }))
    [void]$sp.Children.Add((Bouton '⟳  Lancer maintenant la recherche Windows Update' {
        $r = Demander ("Windows va chercher et installer les mises à jour disponibles, pilotes compris, en arrière-plan. Le PC peut redémarrer selon les mises à jour.`n`nContinuer ?")
        if ($r -eq 'Yes') {
            try { Start-Process 'UsoClient.exe' -ArgumentList 'StartScan' -WindowStyle Hidden; Statut 'Recherche Windows Update lancée. Elle tourne en arrière-plan.' }
            catch { Informer "Impossible de lancer la recherche : $($_.Exception.Message)" }
        }
    }))
    [void]$sp.Children.Add((Bouton '🛠  Réanalyser le matériel' {
        try { Start-Process 'pnputil.exe' -ArgumentList '/scan-devices' -Wait -WindowStyle Hidden; Statut 'Matériel réanalysé. Relance l''analyse pour mettre la page à jour.' }
        catch { }
    }))
    [void]$sp.Children.Add((Bouton '⚙  Ouvrir le Gestionnaire de périphériques' { try { Start-Process 'devmgmt.msc' } catch { } }))
    [void]$sp.Children.Add((TB 'Pour un périphérique en erreur : dans le Gestionnaire de périphériques, clic droit dessus > « Mettre à jour le pilote » > « Rechercher automatiquement ». Si ça ne suffit pas : « Désinstaller le périphérique », puis redémarrer le PC, Windows le réinstalle tout seul.' 12.5 $C.doux))
}

function Page-Checklist {
    trap { Add-Content $FichierLog "$(Get-Date) Checklist : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $rows = New-Object System.Collections.ArrayList
    $tc = Temp-Cpu
    [void]$rows.Add($(if ($null -eq $tc) { Ligne-Etat 'Température CPU' 'Info' 'Non lue' } elseif ($tc -ge 90) { Ligne-Etat 'Température CPU' 'Bad' ('{0:N0} °C, trop chaud' -f $tc) } elseif ($tc -ge 85) { Ligne-Etat 'Température CPU' 'Warn' ('{0:N0} °C, élevée' -f $tc) } else { Ligne-Etat 'Température CPU' 'OK' ('{0:N0} °C' -f $tc) }))
    $tg = Temp-Gpu
    [void]$rows.Add($(if ($null -eq $tg) { Ligne-Etat 'Température GPU' 'Info' 'Non lue' } elseif ($tg -ge 88) { Ligne-Etat 'Température GPU' 'Bad' ('{0:N0} °C, trop chaud' -f $tg) } elseif ($tg -ge 80) { Ligne-Etat 'Température GPU' 'Warn' ('{0:N0} °C, élevée' -f $tg) } else { Ligne-Etat 'Température GPU' 'OK' ('{0:N0} °C' -f $tg) }))
    $fans = @(Capteurs 'Fan')
    if ($fans.Count) {
        $mx = ($fans | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum
        if ($mx -le 0) { [void]$rows.Add((Ligne-Etat 'Ventilateur' 'Warn' 'Arrêté (0 tr/min)')) }
        else { [void]$rows.Add((Ligne-Etat 'Ventilateur' 'OK' ('{0:N0} tr/min (le plus rapide)' -f $mx))) }
    } else {
        [void]$rows.Add((Ligne-Etat 'Ventilateur' 'Info' 'Vitesse non transmise par ce PC (limite du constructeur)'))
    }
    [void]$rows.Add((Ligne-Etat 'Charge CPU' 'Info' ('{0:N0} %' -f (Charge-Cpu))))
    $sp = Carte '✅ En direct (se met à jour toutes les 6 secondes)'
    Rendu-Table $sp $rows
}

# =====================================================================
#  TRAVAIL EN ARRIÈRE-PLAN : la fenêtre reste fluide pendant l'analyse et les tests
# =====================================================================
# Fonctions sans interface, copiées dans l'arrière-plan. « Statut » y est remplacé par une boîte aux lettres.
$FonctionsFond = 'Taille', 'OK', 'Warn', 'Bad', 'Pct', 'PctBon', 'Txt', 'KVB', 'TabB', 'TxtB', 'Alerte', 'Ligne-Etat', 'Grouper-Plantages',
    'Comparer-Mesures', 'Suivre-Evolution', 'Scan-Tout', 'Mesurer-Ping', 'Ligne-Ping', 'Mesurer-Connexion', 'Mesurer-Disque', 'Juger-Disque'
$script:Fond = $null
function Demarrer-Fond([string]$commande, [scriptblock]$fin) {
    if ($script:Fond) { return $false }
    $partage = [hashtable]::Synchronized(@{ Statut = '' })
    $vars = @{ NomsPages = $NomsPages; DossRap = $DossRap; FichierLog = $FichierLog; Partage = $partage }
    foreach ($v in Get-Variable -Name 'P_*') { $vars[$v.Name] = $v.Value }
    $code = "param(`$vars)`nforeach (`$k in `$vars.Keys) { Set-Variable -Name `$k -Value `$vars[`$k] -Scope Global }`n" +
        "`$ErrorActionPreference = 'SilentlyContinue'; `$ProgressPreference = 'SilentlyContinue'`n" +
        "`$script:Pages = [ordered]@{}; `$script:Alertes = New-Object System.Collections.ArrayList`n" +
        "function Statut(`$t) { `$Partage.Statut = `$t }`n"
    foreach ($f in $FonctionsFond) { $code += "function $f {`n$((Get-Command $f -CommandType Function).Definition)`n}`n" }
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($code, $false).AddArgument($vars)
    [void]$ps.AddStatement().AddScript($commande, $false)
    $script:Fond = @{ PS = $ps; RS = $rs; H = $ps.BeginInvoke(); Partage = $partage; Fin = $fin; Vu = '' }
    $timerFond.Start()
    $true
}
function Suivre-Fond {
    $f = $script:Fond
    if (-not $f) { $timerFond.Stop(); return }
    $t = $f.Partage.Statut
    if ($t -and $t -ne $f.Vu) { $f.Vu = $t; $TxtStatut.Text = T $t; if ($script:TxtEtape) { $script:TxtEtape.Text = T $t } }
    if (-not $f.H.IsCompleted) { return }
    $timerFond.Stop(); $script:Fond = $null
    $res = $null
    try { $res = @($f.PS.EndInvoke($f.H))[-1] } catch { Add-Content $FichierLog "$(Get-Date) Fond : $($_.Exception | Out-String)" }
    $f.PS.Dispose(); $f.RS.Dispose()
    try { & $f.Fin $res } catch { Add-Content $FichierLog "$(Get-Date) Fond (fin) : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)" }
}
$timerFond = New-Object System.Windows.Threading.DispatcherTimer
$timerFond.Interval = [TimeSpan]::FromMilliseconds(120)
$timerFond.Add_Tick({ Suivre-Fond })

# =====================================================================
#  OUTILS : refroidissement, carte graphique, disque, connexion, apparence
# =====================================================================
$script:Stress = $null
function Bloc-Outils($titre, $rows) {
    # Garde un seul résultat par test ; il apparaît aussi dans le rapport
    $liste = $script:Pages[$P_Outils]
    foreach ($vieux in @($liste | Where-Object { $_.Titre -eq $titre })) { $liste.Remove($vieux) }
    TabB $P_Outils $titre $rows
}
function Juger-Refroidissement($max, $arret) {
    if ($arret) { return Ligne-Etat 'Verdict' 'Bad' 'Trop chaud : test arrêté par sécurité' }
    if ($max -ge 90) { return Ligne-Etat 'Verdict' 'Warn' 'Chaud en plein effort' }
    if ($max -ge 80) { return Ligne-Etat 'Verdict' 'OK' 'Correct' }
    Ligne-Etat 'Verdict' 'OK' 'Très bon'
}
function Demarrer-Stress([int]$secondes = 60) {
    if ($script:Stress) { return }
    $etat = [hashtable]::Synchronized(@{ Stop = $false })
    $code = {
        param($etat, $fin)
        [Threading.Thread]::CurrentThread.Priority = 'BelowNormal'
        $v = 1.1
        # Double sécurité : le travail s'arrête tout seul à l'heure prévue, même si l'interface se bloque
        while (-not $etat.Stop -and [DateTime]::UtcNow -lt $fin) { for ($i = 0; $i -lt 20000; $i++) { $v = [math]::Sqrt($v * 1.7 + $i) } }
    }
    $nb = [Environment]::ProcessorCount
    $pool = [runspacefactory]::CreateRunspacePool(1, $nb); $pool.Open()
    $fin = [DateTime]::UtcNow.AddSeconds($secondes)
    $travaux = foreach ($n in 1..$nb) {
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($code).AddArgument($etat).AddArgument($fin)
        [pscustomobject]@{ PS = $ps; H = $ps.BeginInvoke() }
    }
    $script:Stress = @{ Etat = $etat; Pool = $pool; Travaux = @($travaux); Fin = $fin; Duree = $secondes; Debut = (Temp-Cpu); Max = (Temp-Cpu); Trop = $false; Annule = $false }
}
function Arreter-Stress([switch]$Annule) {
    if (-not $script:Stress) { return }
    $st = $script:Stress; $script:Stress = $null
    $st.Etat.Stop = $true
    foreach ($j in $st.Travaux) { try { [void]$j.PS.EndInvoke($j.H) } catch { }; $j.PS.Dispose() }
    $st.Pool.Close(); $st.Pool.Dispose()
    if ($Annule -or $null -eq $st.Max) { return }
    Bloc-Outils 'Résultat du test de refroidissement' @(
        Ligne-Etat 'Température au départ' 'Info' ('{0:N0} °C' -f $st.Debut)
        Ligne-Etat 'Température maximale' 'Info' ('{0:N0} °C' -f $st.Max)
        Juger-Refroidissement $st.Max $st.Trop
    )
    Retirer-Alerte 'Refroidissement*'
    if ($st.Trop) { Alerte 'rouge' ('Refroidissement insuffisant : {0:N0} °C en plein effort.' -f $st.Max) }
    elseif ($st.Max -ge 90) { Alerte 'orange' ('Refroidissement un peu juste : {0:N0} °C en plein effort.' -f $st.Max) }
}
function Suivre-Stress {
    if (-not $script:Stress) { return }
    $st = $script:Stress
    Lire-Capteurs -Update | Out-Null
    $tc = Temp-Cpu
    if ($null -ne $tc -and $tc -gt $st.Max) { $st.Max = $tc }
    if ($null -eq $tc -or $tc -ge 95) { $st.Trop = $null -ne $tc; Arreter-Stress -Annule:($null -eq $tc) }
    elseif ([DateTime]::UtcNow -ge $st.Fin) { Arreter-Stress }
    if ($script:Stress) { Statut ('Test de refroidissement : {0:N0} °C, encore {1:N0} s' -f $tc, [math]::Max(0, ($st.Fin - [DateTime]::UtcNow).TotalSeconds)) }
    else {
        Statut $(if ($null -eq $tc) { 'Test arrêté : la température n''est plus lue.' } else { 'Test de refroidissement terminé.' })
        if ($Menu.SelectedItem -eq $P_Outils) { Afficher-Page $P_Outils }
    }
}
function Mesurer-Ping($adresse, [int]$nb = 10) {
    $ping = New-Object Net.NetworkInformation.Ping; $temps = @()
    foreach ($i in 1..$nb) {
        Statut "Test de connexion : $adresse ($i/$nb)…"
        try { $rep = $ping.Send($adresse, 1000); if ("$($rep.Status)" -eq 'Success') { $temps += [double]$rep.RoundtripTime } } catch { }
        Start-Sleep -Milliseconds 150
    }
    $ping.Dispose()
    $moy = ($temps | Measure-Object -Average).Average
    $gigue = $(if ($temps.Count -gt 1) { (@(1..($temps.Count - 1) | ForEach-Object { [math]::Abs($temps[$_] - $temps[$_ - 1]) }) | Measure-Object -Average).Average })
    [pscustomobject]@{ Moyenne = $moy; Gigue = $gigue; Perte = 100 * ($nb - $temps.Count) / $nb }
}
function Ligne-Ping($nom, $m, $limite) {
    if ($m.Perte -ge 100) { return Ligne-Etat $nom 'Warn' 'Aucune réponse (coupure, ou réponse bloquée par le réseau)' }
    $txt = '{0:N0} ms, variation {1:N0} ms, {2:N0} % de perte' -f $m.Moyenne, [double]$m.Gigue, $m.Perte
    Ligne-Etat $nom $(if ($m.Perte -ge 10) { 'Bad' } elseif ($m.Perte -gt 0 -or $m.Moyenne -gt $limite) { 'Warn' } else { 'OK' }) $txt
}
function Mesurer-Connexion {
    $box = (Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1).IPv4DefaultGateway.NextHop | Select-Object -First 1
    $rows = @()
    if ($box) { $mb = Mesurer-Ping $box; $rows += Ligne-Ping 'PC vers la box' $mb 15 } else { $rows += Ligne-Etat 'PC vers la box' 'Bad' 'Aucune box trouvée' }
    $mi = Mesurer-Ping '1.1.1.1'; $rows += Ligne-Ping 'PC vers internet' $mi 60
    $chrono = [Diagnostics.Stopwatch]::StartNew()
    try { [void][Net.Dns]::GetHostAddresses('www.wikipedia.org'); $rows += Ligne-Etat 'Recherche d''un site (DNS)' $(if ($chrono.ElapsedMilliseconds -gt 300) { 'Warn' } else { 'OK' }) "$($chrono.ElapsedMilliseconds) ms" }
    catch { $rows += Ligne-Etat 'Recherche d''un site (DNS)' 'Bad' 'Échec : le site n''a pas été trouvé' }
    if ($box -and $mb.Perte -lt 100 -and ($mb.Perte -gt 0 -or $mb.Moyenne -gt 15)) { $rows += Ligne-Etat 'Conseil' 'Info' 'Le souci est entre le PC et la box : essaie un câble ou rapproche-toi du Wi-Fi.' }
    elseif ($box -and $mb.Perte -eq 0 -and $mi.Perte -gt 0 -and $mi.Perte -lt 100) { $rows += Ligne-Etat 'Conseil' 'Info' 'La box répond bien : le souci vient plutôt de la ligne ou de l''opérateur. Redémarre la box.' }
    , $rows
}
# ---------- Disque : fichier temporaire lu et écrit sans le cache de Windows, effacé tout seul à la fermeture
function Mesurer-Disque([string]$dossier = $env:TEMP, [int]$mo = 512) {
    if (-not ('DiagDisque' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class DiagDisque {
  [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)] static extern SafeFileHandle CreateFileW(string n, uint a, uint s, IntPtr p, uint d, uint f, IntPtr t);
  [DllImport("kernel32", SetLastError=true)] static extern bool ReadFile(SafeFileHandle h, IntPtr b, int n, out int lu, IntPtr o);
  [DllImport("kernel32", SetLastError=true)] static extern bool WriteFile(SafeFileHandle h, IntPtr b, int n, out int ecrit, IntPtr o);
  [DllImport("kernel32", SetLastError=true)] static extern bool SetFilePointerEx(SafeFileHandle h, long d, IntPtr r, uint m);
  [DllImport("kernel32")] static extern IntPtr VirtualAlloc(IntPtr a, UIntPtr n, uint t, uint p);
  [DllImport("kernel32")] static extern bool VirtualFree(IntPtr a, UIntPtr n, uint t);
  static void V(bool ok) { if (!ok) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); }
  const int Bloc = 8 << 20;
  public class Test : IDisposable {
    SafeFileHandle h; IntPtr buf; long taille;
    public Test(string chemin) {
      // NO_BUFFERING | WRITE_THROUGH | DELETE_ON_CLOSE, fichier neuf uniquement
      h = CreateFileW(chemin, 0xC0010000, 0, IntPtr.Zero, 1, 0x20000000 | 0x80000000 | 0x04000000, IntPtr.Zero);
      V(!h.IsInvalid);
      buf = VirtualAlloc(IntPtr.Zero, (UIntPtr)Bloc, 0x3000, 4);
      byte[] r = new byte[Bloc]; new Random().NextBytes(r); Marshal.Copy(r, 0, buf, Bloc);
    }
    public double Ecrire(int mo, int maxMs) {
      var c = Stopwatch.StartNew(); int n; long but = (long)mo << 20;
      while (taille < but && (c.ElapsedMilliseconds < maxMs || taille == 0)) { V(WriteFile(h, buf, Bloc, out n, IntPtr.Zero)); taille += n; }
      return taille / 1e6 / c.Elapsed.TotalSeconds;
    }
    public double Lire(int maxMs) {
      V(SetFilePointerEx(h, 0, IntPtr.Zero, 0)); var c = Stopwatch.StartNew(); int n; long lu = 0;
      while (lu < taille && (c.ElapsedMilliseconds < maxMs || lu == 0)) { V(ReadFile(h, buf, Bloc, out n, IntPtr.Zero)); if (n == 0) break; lu += n; }
      return lu / 1e6 / c.Elapsed.TotalSeconds;
    }
    public double Petits(int maxMs) {
      var al = new Random(); var c = Stopwatch.StartNew(); int n; long nb = 0, places = taille / 4096;
      while (c.ElapsedMilliseconds < maxMs) { V(SetFilePointerEx(h, (long)(al.NextDouble() * places) * 4096, IntPtr.Zero, 0)); V(ReadFile(h, buf, 4096, out n, IntPtr.Zero)); nb++; }
      return nb * 4096 / 1e6 / c.Elapsed.TotalSeconds;
    }
    public void Dispose() { h.Dispose(); if (buf != IntPtr.Zero) { VirtualFree(buf, UIntPtr.Zero, 0x8000); buf = IntPtr.Zero; } }
  }
}
'@
    }
    $lettre = [IO.Path]::GetPathRoot($dossier).TrimEnd('\')
    if ((Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$lettre'").FreeSpace -lt 2GB) { return @{ Erreur = 'Pas assez de place : il faut 2 Go libres.' } }
    $test = $null
    try {
        $test = New-Object DiagDisque+Test (Join-Path $dossier "diagnostic-pc-$([guid]::NewGuid().ToString('N')).tmp") -ErrorAction Stop
        Statut 'Test du disque : écriture…'; $ec = $test.Ecrire($mo, 12000)
        Statut 'Test du disque : lecture…'; $le = $test.Lire(12000)
        Statut 'Test du disque : petits fichiers…'; $pe = $test.Petits(3000)
        return @{ Ecriture = $ec; Lecture = $le; Petits = $pe }
    } catch {
        Add-Content $FichierLog "$(Get-Date) Disque : $($_.Exception | Out-String)"
        return @{ Erreur = 'Le test du disque a échoué.' }
    } finally { if ($test) { $test.Dispose() } }
}
function Juger-Disque($m) {
    if (-not $m -or $m.Erreur) { return Ligne-Etat 'Verdict' 'Warn' $(if ($m.Erreur) { $m.Erreur } else { 'Le test du disque a échoué.' }) }
    Ligne-Etat 'Lecture' 'Info' ('{0:N0} Mo/s' -f $m.Lecture)
    Ligne-Etat 'Écriture' 'Info' ('{0:N0} Mo/s' -f $m.Ecriture)
    Ligne-Etat 'Petits fichiers' 'Info' ('{0:N1} Mo/s' -f $m.Petits)
    if ($m.Lecture -ge 1500) { Ligne-Etat 'Verdict' 'OK' 'Très rapide (niveau SSD NVMe)' }
    elseif ($m.Lecture -ge 300) { Ligne-Etat 'Verdict' 'OK' 'Rapide (niveau SSD)' }
    elseif ($m.Lecture -ge 60) { Ligne-Etat 'Verdict' 'Info' 'Normal pour un disque dur, lent pour un SSD' }
    else { Ligne-Etat 'Verdict' 'Warn' 'Lent' }
}
function Finir-Disque($m) {
    Bloc-Outils 'Résultat du test du disque' (Juger-Disque $m)
    Retirer-Alerte 'Disque lent*'
    if ($m -and -not $m.Erreur -and $m.Lecture -lt 60) { Alerte 'orange' ('Disque lent : {0:N0} Mo/s en lecture.' -f $m.Lecture) }
    Statut 'Test du disque terminé.'
}
function Retirer-Alerte($motif) { foreach ($vieux in @($script:Alertes | Where-Object { $_.Msg -like $motif })) { $script:Alertes.Remove($vieux) } }

# ---------- Carte graphique : une page du navigateur la fait travailler, l'appli surveille la température
$script:TestGpu = $null
$PageGpu = Join-Path $Racine 'outils\gpu.html'
function Temp-GpuMax { $l = @(Capteurs 'Temperature' | Where-Object { $_.HwType -like 'Gpu*' }); if ($l.Count) { ($l | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum } else { $null } }
function Charge-Gpu { $l = @(Capteurs 'Load' | Where-Object { $_.HwType -like 'Gpu*' -and $_.S.Name -match 'Core|3D' }); if ($l.Count) { ($l | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum } else { $null } }
function Ecrire-EtatGpu($temp, $reste, [bool]$fini) {
    $heure = [long]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalMilliseconds
    $j = @{ heure = $heure; temp = $temp; reste = $reste; fini = $fini; langue = $script:Langue } | ConvertTo-Json -Compress
    try { [IO.File]::WriteAllText((Join-Path $DossRap 'gpu-etat.js'), "recevoir($j);") } catch { }
}
function Demarrer-TestGpu([int]$secondes = 60) {
    $t0 = Temp-GpuMax
    if ($script:TestGpu -or $null -eq $t0) { return }
    # Les 10 premières secondes servent à ouvrir la page
    $script:TestGpu = @{ Fin = [DateTime]::UtcNow.AddSeconds($secondes + 10); Debut = $t0; Max = $t0; Charge = 0.0; ChargeLue = $false; Duree = $secondes; Effort = 0.0; Vu = [DateTime]::UtcNow }
    Ecrire-EtatGpu $t0 $secondes $false
}
function Arreter-TestGpu([switch]$Annule, [bool]$Trop = $false) {
    if (-not $script:TestGpu) { return }
    $g = $script:TestGpu; $script:TestGpu = $null
    Ecrire-EtatGpu $g.Max 0 $true
    if ($Annule) { return }
    $rows = @(
        Ligne-Etat 'Température au départ' 'Info' ('{0:N0} °C' -f $g.Debut)
        Ligne-Etat 'Température maximale' 'Info' ('{0:N0} °C' -f $g.Max)
    )
    if ($g.ChargeLue) { $rows += Ligne-Etat 'Travail maximal' 'Info' ('{0:N0} %' -f $g.Charge) }
    Retirer-Alerte 'Carte graphique * chaude*'
    if ($Trop) { $rows += Ligne-Etat 'Verdict' 'Bad' 'Trop chaud : test arrêté par sécurité'; Alerte 'rouge' ('Carte graphique trop chaude : {0:N0} °C en plein effort.' -f $g.Max) }
    elseif ($g.ChargeLue -and $g.Effort -lt $g.Duree / 2) { $rows += Ligne-Etat 'Verdict' 'Warn' 'Test non valable : la carte graphique n''a pas assez travaillé. Garde la page du test visible et recommence.' }
    elseif ($g.Max -ge 83) { $rows += Ligne-Etat 'Verdict' 'Warn' 'Chaud en plein effort'; Alerte 'orange' ('Carte graphique un peu chaude : {0:N0} °C en plein effort.' -f $g.Max) }
    else { $rows += Ligne-Etat 'Verdict' 'OK' $(if ($g.Max -ge 75) { 'Correct' } else { 'Très bon' }) }
    Bloc-Outils 'Résultat du test de la carte graphique' $rows
}
function Suivre-TestGpu {
    if (-not $script:TestGpu) { return }
    $g = $script:TestGpu
    Lire-Capteurs -Update | Out-Null
    $tg = Temp-GpuMax; $ch = Charge-Gpu
    $la = [DateTime]::UtcNow; $pas = ($la - $g.Vu).TotalSeconds; $g.Vu = $la
    if ($null -ne $ch) { $g.ChargeLue = $true; if ($ch -ge 50) { $g.Effort += $pas }; if ($ch -gt $g.Charge) { $g.Charge = $ch } }
    if ($null -ne $tg -and $tg -gt $g.Max) { $g.Max = $tg }
    $reste = [math]::Max(0, ($g.Fin - [DateTime]::UtcNow).TotalSeconds)
    if ($null -eq $tg) { Arreter-TestGpu -Annule }
    elseif ($tg -ge 88) { Arreter-TestGpu -Trop $true }
    elseif ($reste -le 0) { Arreter-TestGpu }
    if ($script:TestGpu) { Ecrire-EtatGpu $tg $reste $false; Statut ('Test de la carte graphique : {0:N0} °C, encore {1:N0} s' -f $tg, $reste) }
    else {
        Statut $(if ($null -eq $tg) { 'Test arrêté : la température n''est plus lue.' } else { 'Test de la carte graphique terminé.' })
        if ($Menu.SelectedItem -eq $P_Outils) { Afficher-Page $P_Outils }
    }
}
function Page-Outils {
    trap { Add-Content $FichierLog "$(Get-Date) Outils : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $sp = Carte '🌡 Test de refroidissement (1 minute)'
    [void]$sp.Children.Add((TB 'Fait travailler le processeur à fond et regarde s''il reste au frais. Le test s''arrête tout seul à 95 °C. Ferme d''abord tes jeux et tes logiciels.' 13.5 $C.doux))
    if ($script:Stress) { [void]$sp.Children.Add((Bouton '■  Arrêter le test' { Arreter-Stress -Annule; Statut 'Test arrêté.'; Afficher-Page $P_Outils })) }
    elseif ($null -eq (Temp-Cpu)) { [void]$sp.Children.Add((Bandeau 'orange' '⚠ La température du processeur n''est pas lue sur ce PC, donc le test est bloqué.' 'Active les capteurs dans la page « Ventilos & températures ».')) }
    elseif (-not $script:TestGpu) { [void]$sp.Children.Add((Bouton '▶  Lancer le test' { Restaurer-Ventilos; Demarrer-Stress 60; Afficher-Page $P_Outils } 'Prim')) }

    if (Test-Path $PageGpu) {
        $sp = Carte '🎮 Test de la carte graphique (1 minute)'
        [void]$sp.Children.Add((TB 'Ouvre une page dans ton navigateur qui fait travailler la carte graphique à fond. Garde cette page visible. Le test s''arrête tout seul à 88 °C.' 13.5 $C.doux))
        if ($script:TestGpu) { [void]$sp.Children.Add((Bouton '■  Arrêter le test' { Arreter-TestGpu -Annule; Statut 'Test arrêté.'; Afficher-Page $P_Outils })) }
        elseif ($null -eq (Temp-GpuMax)) { [void]$sp.Children.Add((Bandeau 'orange' '⚠ La température de la carte graphique n''est pas lue sur ce PC, donc le test est bloqué.' 'Active les capteurs dans la page « Ventilos & températures ».')) }
        elseif (-not $script:Stress) {
            # explorer.exe ouvre la page sans les droits administrateur de l'appli
            [void]$sp.Children.Add((Bouton '▶  Lancer le test' { Restaurer-Ventilos; Demarrer-TestGpu 60; Start-Process 'explorer.exe' "`"$PageGpu`""; Afficher-Page $P_Outils } 'Prim'))
        }
    }

    $sp = Carte '💾 Test des disques (30 secondes)'
    [void]$sp.Children.Add((TB 'Mesure la vitesse du disque de Windows avec un fichier temporaire de 512 Mo, effacé à la fin. Ferme d''abord les téléchargements et les jeux.' 13.5 $C.doux))
    $bd = Bouton $(if ($script:Fond) { 'Test en cours…' } else { '▶  Tester le disque' }) { if (Demarrer-Fond 'Mesurer-Disque' { param($m) Finir-Disque $m; Afficher-Page $Menu.SelectedItem }) { Afficher-Page $P_Outils } } 'Prim'
    $bd.IsEnabled = -not $script:Fond; [void]$sp.Children.Add($bd)

    $sp = Carte '🌐 Test de connexion (10 secondes)'
    [void]$sp.Children.Add((TB 'Montre si les coupures ou les lags viennent du Wi-Fi, de la box ou d''internet. Envoie quelques petits signaux à ta box et au serveur public 1.1.1.1.' 13.5 $C.doux))
    $bc = Bouton $(if ($script:Fond) { 'Test en cours…' } else { '▶  Tester la connexion' }) { if (Demarrer-Fond 'Mesurer-Connexion' { param($rows) Bloc-Outils 'Résultat du test de connexion' $rows; Statut 'Test de connexion terminé.'; Afficher-Page $Menu.SelectedItem }) { Afficher-Page $P_Outils } } 'Prim'
    $bc.IsEnabled = -not $script:Fond; [void]$sp.Children.Add($bc)

    $sp = Carte '🎨 Apparence et langue'
    foreach ($choix in @(
        @{ Titre = 'Thème'; Cle = 'Theme'; Opts = @(@('pc', 'Comme le PC'), @('sombre', 'Sombre'), @('clair', 'Clair')) },
        @{ Titre = 'Couleur des boutons et de la courbe'; Cle = 'Couleur'; Opts = @(@('noir', 'Noir et blanc'), @('bleu', 'Bleu'), @('violet', 'Violet')) },
        @{ Titre = 'Langue (l''appli redémarre)'; Cle = 'Langue'; Opts = @(@('pc', 'Comme le PC'), @('fr', 'Français'), @('en', 'English')) })) {
        $lib = TB $choix.Titre 13 $C.doux; $lib.Margin = '0,6,0,0'; [void]$sp.Children.Add($lib)
        $ligne = New-Object Windows.Controls.StackPanel; $ligne.Orientation = 'Horizontal'
        foreach ($o in $choix.Opts) {
            $actif = $script:Reglages[$choix.Cle] -eq $o[0]
            $bt = Bouton $(if ($actif) { "✓  $(T $o[1])" } else { $o[1] }) { Changer-Reglage $this.Tag[0] $this.Tag[1] } $(if ($actif) { 'Prim' } else { 'Act' })
            $bt.Tag = @($choix.Cle, $o[0]); $bt.Margin = '0,6,8,4'
            [void]$ligne.Children.Add($bt)
        }
        [void]$sp.Children.Add($ligne)
    }
}
# Texte court à coller sur Discord ou dans un message : aucune info privée
function Texte-Resume {
    $ver = Verdict; $comp = ($script:Pages[$P_Accueil] | Where-Object { $_.Titre -eq 'Composants' } | Select-Object -First 1).Data
    $lignes = @("Diagnostic PC du $(Get-Date -Format 'dd/MM/yyyy') : $($ver.Titre) ($($ver.Detail))", "PC : $($script:InfoPC)")
    foreach ($k in $comp.Keys) { $lignes += "$k : $($comp[$k])" }
    foreach ($a in $script:Alertes) { $lignes += "- $($a.Msg)" }
    $lignes = $lignes | ForEach-Object { T $_ }
    $ancien = $script:Masquer; $script:Masquer = $true
    $txt = Masquer-Noms ($lignes -join "`r`n")
    $script:Masquer = $ancien
    $txt
}

# ---------- pages
function Afficher-Page($nom) {
    trap { Add-Content $FichierLog "$(Get-Date) Page : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $enRafraich = $script:Refresh; $offset = $Zone.VerticalOffset
    $Contenu.Children.Clear()
    $script:LiveTuiles = @{}; $script:LiveCapt = @{}; $script:Canvas = $null
    $TxtTitre.Text = ($nom -replace '^\S+\s+', '')
    if (-not $enRafraich) { $Zone.ScrollToTop() }

    if ($nom -eq $P_Accueil) {
        $wp = New-Object Windows.Controls.WrapPanel
        [void]$Contenu.Children.Add($wp)
        Tuile $wp 'cpu' '⚙ Processeur'
        Tuile $wp 'ram' '🧠 Mémoire RAM'
        Tuile $wp 'tcpu' '🌡 Température CPU'
        Tuile $wp 'tgpu' '🌡 Température GPU'
        Tuile $wp 'fan' '🌀 Ventilateurs'
        $ver = Verdict
        $sp = Carte '📋 Bilan'
        $tv = TB $ver.Titre 24 $C[$ver.Niveau] $true; [void]$sp.Children.Add($tv)
        $td = TB $ver.Detail 13.5 $C.doux; $td.Margin = '0,2,0,12'; [void]$sp.Children.Add($td)
        if (-not $EstAdmin) { [void]$sp.Children.Add((Bandeau 'orange' '⚠ Lancé sans droits administrateur : certaines infos manquent.')) }
        foreach ($a in ($script:Alertes | Sort-Object { if ($_.Niveau -eq 'rouge') { 0 } else { 1 } })) {
            [void]$sp.Children.Add((Bandeau $a.Niveau "$(if ($a.Niveau -eq 'rouge') { '⛔' } else { '⚠' })  $($a.Msg)" (Conseil $a.Msg)))
        }
    }
    if ($nom -eq $P_Live) { Page-Live }
    if ($nom -eq $P_Check) { Page-Checklist }
    if ($nom -eq $P_Peri) { Actions-Pilotes }
    if ($nom -eq $P_Outils) { Page-Outils }

    foreach ($b in $script:Pages[$nom]) {
        $sp = Carte $b.Titre
        switch ($b.Type) {
            'kv'    { Rendu-KV $sp $b.Data }
            'table' { Rendu-Table $sp $b.Data }
            'txt'   { [void]$sp.Children.Add((Valeur-UI $b.Data)) }
        }
    }
    Maj-Live
    if ($enRafraich) { $Zone.ScrollToVerticalOffset($offset) }
}

function Bandeau($niveau, $texte, $conseil = '') {
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = 8; $b.Padding = '14,10'; $b.Margin = '0,0,0,8'
    $b.Background = switch ($niveau) { 'rouge' { $C.frouge } 'vert' { $C.fvert } default { $C.forange } }
    $pile = New-Object Windows.Controls.StackPanel
    [void]$pile.Children.Add((TB $texte 13.5 $C.txt))
    if ($conseil) { $aide = TB "👉 Que faire : $conseil" 13 $C.txt; $aide.Margin = '0,5,0,0'; [void]$pile.Children.Add($aide) }
    $b.Child = $pile
    $b
}

function Page-Live {
    trap { Add-Content $FichierLog "$(Get-Date) Live : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    if (-not $script:PC) {
        $sp = Carte '🌀 Activer la lecture des ventilateurs'
        [void]$sp.Children.Add((TB 'Windows ne donne pas tout seul la vitesse des ventilateurs ni les températures précises. Un clic installe les 2 composants gratuits nécessaires : le module capteurs (gardé sur la clé, une seule fois) et le petit pilote PawnIO (sur ce PC).' 13.5 $C.txt))
        if ($script:ErreurLHM) { [void]$sp.Children.Add((Bandeau 'rouge' "Erreur au chargement : $($script:ErreurLHM)")) }
        [void]$sp.Children.Add((Bouton '⬇  Activer les ventilateurs et températures' {
            try {
                $this.IsEnabled = $false
                Activer-Capteurs
                Statut $(if ($script:PC) { 'Capteurs chargés. Mise à jour toutes les 1,5 seconde.' } else { "Capteurs non chargés : $($script:ErreurLHM)" })
                Afficher-Page $P_Live
            } catch {
                Informer "Impossible d'activer les capteurs : $($_.Exception.Message)`n`nVérifie la connexion internet (nécessaire la 1re fois)."
                $this.IsEnabled = $true
            }
        }))
        if ($script:FansWmi.Count) {
            $spf = Carte '🌀 Ventilateurs (lus par le BIOS ou HWiNFO)'
            foreach ($f in $script:FansWmi.Values) { Ligne-Capteur $spf $f -AvecBarre }
        } else {
            $sph = Carte '🌀 Ventilateurs'
            Aide-HWiNFO $sph
        }
        $zones = foreach ($z in Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature) {
            [pscustomobject]@{ 'Zone thermique' = $z.InstanceName; 'Température' = ('{0:N0} °C' -f ($z.CurrentTemperature / 10 - 273.15)) }
        }
        $sp2 = Carte '🌡 Températures fournies par Windows (approximatives)'
        Rendu-Table $sp2 $zones
        return
    }

    # ----- Courbe en direct
    $cg = Carte '📈 Courbe (environ 5 dernières minutes)'
    $leg = New-Object Windows.Controls.StackPanel; $leg.Orientation = 'Horizontal'; $leg.Margin = '0,0,0,8'
    foreach ($item in @(@('Température CPU', $C.courbe), @('Température GPU', $C.orange), @('Charge CPU (pointillés)', $C.doux), @('Ventilateur (tr/min)', $C.fan))) {
        $pt = TB ("● " + (T $item[0]) + "    ") 12.5 $item[1]; [void]$leg.Children.Add($pt)
    }
    [void]$cg.Children.Add($leg)
    $script:Canvas = New-Object Windows.Controls.Canvas
    $script:Canvas.Width = 860; $script:Canvas.Height = 180; $script:Canvas.Background = $C.fondBarre
    [void]$cg.Children.Add($script:Canvas)
    if (-not (@(Capteurs 'Fan').Count)) {
        [void]$cg.Children.Add((TB 'Pas de vitesse de ventilateur transmise par ce PC : la courbe ne montre que les températures et la charge.' 12.5 $C.orange))
    }
    Dessiner-Courbe

    $fans = @(Capteurs 'Fan')
    $temps = @(Capteurs 'Temperature')
    $sp = Carte '🌀 Ventilateurs (en direct)'
    if ($fans.Count) {
        foreach ($f in $fans) { Ligne-Capteur $sp $f -AvecBarre }
        $ctrl = @(Capteurs 'Control')
        if ($ctrl.Count) {
            $h = TB 'Puissance de pilotage des ventilateurs' 12.5 $C.doux $true; $h.Margin = '0,14,0,4'; [void]$sp.Children.Add($h)
            foreach ($pil in $ctrl) { Ligne-Capteur $sp $pil -AvecBarre }
        }
    } else {
        if (-not (PawnIO-Installe)) {
            [void]$sp.Children.Add((TB 'Il manque le pilote PawnIO sur ce PC pour lire les ventilateurs.' 14 $C.orange $true))
            [void]$sp.Children.Add((Bouton '🔧  Installer le pilote PawnIO (une fois par PC)' {
                try { $this.IsEnabled = $false; Activer-Capteurs; Afficher-Page $P_Live }
                catch { Informer "Erreur : $($_.Exception.Message)"; $this.IsEnabled = $true }
            }))
        } elseif ($script:Portable) {
            Aide-HWiNFO $sp
            [void]$sp.Children.Add((TB "Ce PC portable ($($script:InfoPC)) ne transmet pas la vitesse de son ventilateur à Windows." 14 $C.orange $true))
            [void]$sp.Children.Add((TB 'C''est un choix du fabricant : le ventilateur est piloté en interne par la carte mère, sans capteur accessible. Tout a été essayé (puces de la carte mère, contrôleur interne, BIOS). Les températures ci-dessous permettent quand même de vérifier que le refroidissement marche : si le processeur reste sous 85 °C en plein effort, le ventilateur fait son travail.' 13 $C.doux))
        } else {
            [void]$sp.Children.Add((TB 'Aucun ventilateur détecté sur la carte mère.' 14 $C.orange $true))
            [void]$sp.Children.Add((TB 'Les ventilateurs sont peut-être branchés sur l''alimentation ou un contrôleur RGB non pris en charge, ou la puce de cette carte mère n''est pas encore reconnue. Vérifie aussi que les ventilateurs tournent physiquement.' 13 $C.doux))
        }
    }
    # ----- Contrôle des ventilateurs
    $pilotables = @(Capteurs 'Control' | Where-Object { $null -ne $_.S.Control })
    $spc = Carte '🎛 Contrôle des ventilateurs'
    if ($script:MsgSecurite) { [void]$spc.Children.Add((Bandeau 'rouge' $script:MsgSecurite)) }
    if ($pilotables.Count) {
        [void]$spc.Children.Add((TB 'Déplace un curseur pour imposer une vitesse. « Auto » rend la main au PC. Tout repasse en automatique quand tu fermes l''appli, et aussi tout seul si le processeur dépasse 90 °C ou la carte graphique 88 °C.' 13 $C.doux))
        foreach ($x in $pilotables) {
            $ctl = $x.S.Control
            $g = New-Object Windows.Controls.Grid; $g.Margin = '0,10,0,0'
            foreach ($w in '2*', '280', '150', 'Auto') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
            $nsp = New-Object Windows.Controls.StackPanel
            [void]$nsp.Children.Add((TB "$($x.S.Name)" 14 $C.txt $true))
            [void]$nsp.Children.Add((TB "$($x.Hw)" 11.5 $C.doux))
            [void]$g.Children.Add($nsp)

            $lbl = TB '' 13.5 $C.txt $true; $lbl.VerticalAlignment = 'Center'; $lbl.Margin = '14,0,0,0'
            [Windows.Controls.Grid]::SetColumn($lbl, 2); [void]$g.Children.Add($lbl)

            $sl = New-Object Windows.Controls.Slider
            $sl.Minimum = [math]::Max(0, [double]$ctl.MinSoftwareValue)
            $sl.Maximum = $(if ($ctl.MaxSoftwareValue -gt 0) { [double]$ctl.MaxSoftwareValue } else { 100 })
            $sl.TickFrequency = 5; $sl.IsSnapToTickEnabled = $true; $sl.VerticalAlignment = 'Center'
            $manuel = [string]$ctl.ControlMode -eq 'Software'
            $sl.Value = $(if ($manuel) { [double]$ctl.SoftwareValue } elseif ($null -ne $x.S.Value) { [double]$x.S.Value } else { 50 })
            $lbl.Text = T $(if ($manuel) { '{0:N0} % (manuel)' -f $ctl.SoftwareValue } else { 'Auto' })
            $lbl.Foreground = $(if ($manuel) { $C.acc } else { $C.vert })
            $tag = @{ Ctrl = $ctl; Lbl = $lbl; Id = $x.S.Identifier.ToString() }
            $sl.Tag = $tag
            $sl.Add_ValueChanged({ param($s, $e) Regler-Ventilo $s.Tag $e.NewValue })
            [Windows.Controls.Grid]::SetColumn($sl, 1); [void]$g.Children.Add($sl)

            $ba = Bouton 'Auto' { param($s, $e)
                $t = $s.Tag
                try { $t.Ctrl.SetDefault() } catch { }
                $script:ControlesManuels.Remove($t.Id)
                $t.Lbl.Text = 'Auto'; $t.Lbl.Foreground = $C.vert
            }
            $ba.Tag = $tag; $ba.Margin = '10,0,0,0'; $ba.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($ba, 3); [void]$g.Children.Add($ba)
            [void]$spc.Children.Add($g)
        }
        [void]$spc.Children.Add((Bouton '↺  Tout remettre en automatique' {
            Restaurer-Ventilos; $script:MsgSecurite = ''
            Statut 'Tous les ventilateurs sont en automatique.'
            Afficher-Page $P_Live
        }))
    } elseif ($script:Portable) {
        [void]$spc.Children.Add((TB 'Aucun ventilateur pilotable sur ce PC portable.' 14 $C.orange $true))
        [void]$spc.Children.Add((TB 'Sur la plupart des portables, le ventilateur est commandé par un contrôleur interne propre à chaque modèle. Le piloter demande des réglages spécifiques au modèle (c''est ce que fait NoteBook FanControl, avec une configuration par modèle). Les modifier à l''aveugle peut faire surchauffer le PC, donc l''appli ne le fait pas.' 13 $C.doux))
    } else {
        [void]$spc.Children.Add((TB 'Aucun ventilateur pilotable détecté.' 14 $C.orange $true))
        [void]$spc.Children.Add((TB 'Vérifie que le pilote PawnIO est installé. Dans le BIOS, les ventilateurs doivent être en mode PWM ou DC (pas en « Full speed »).' 13 $C.doux))
    }

    $sp2 = Carte '🌡 Températures (en direct)'
    if ($temps.Count) { foreach ($t in $temps) { Ligne-Capteur $sp2 $t -AvecBarre } } else { [void]$sp2.Children.Add((TB 'Aucune température lisible (installe PawnIO, bouton ci-dessus).' 13 $C.doux)) }

    foreach ($grp in @(@('Load', '📊 Charge des composants'), @('Clock', '⏱ Fréquences'), @('Power', '⚡ Consommation électrique'), @('Voltage', '🔋 Tensions'))) {
        $l = @(Capteurs $grp[0])
        if (-not $l.Count) { continue }
        $exp = New-Object Windows.Controls.Expander
        $exp.Header = TB "$($grp[1]) ($($l.Count) capteurs)" 15 $C.acc $true
        $exp.Foreground = $C.txt; $exp.Margin = '0,0,0,14'
        $b = New-Object Windows.Controls.Border; $b.Background = $C.carte; $b.CornerRadius = 12; $b.Padding = '20,12'; $b.Margin = '0,6,0,0'
        $inner = New-Object Windows.Controls.StackPanel
        foreach ($x in $l) { Ligne-Capteur $inner $x -AvecBarre:($grp[0] -eq 'Load') }
        $b.Child = $inner; $exp.Content = $b
        [void]$Contenu.Children.Add($exp)
    }
}

# =====================================================================
#  EXPORT HTML
# =====================================================================
$script:Masquer = $false
$InfosPrivees = '^(N° (de )?série|MAC$|Adresse IP$|Passerelle|DNS$|Wi-Fi \(réseau\)|Identifiant$)'
# Rapport à partager : cache le nom du PC et de l'utilisateur partout où ils apparaissent
function Masquer-Noms([string]$s) {
    if (-not $script:Masquer) { return $s }
    foreach ($mot in $env:COMPUTERNAME, $env:USERNAME) {
        if ($mot -and $mot.Length -ge 3) { $s = $s -replace "(?<![\p{L}\d])$([regex]::Escape($mot))(?![\p{L}\d])", '[masqué]' }
    }
    $s
}
function Valeur-Export($cle, $v) { if ($script:Masquer -and $cle -match $InfosPrivees -and (Txt $v) -ne '-') { '[masqué]' } else { $v } }
function E($s) { [System.Net.WebUtility]::HtmlEncode((Masquer-Noms (T ([string]$s)))) }
function Cell-Html($v) {
    if ($v -is [psobject] -and $v.PSObject.Properties['__pct']) {
        $c = if ($v.Bon) { if ($v.__pct -le 20) { 'rouge' } elseif ($v.__pct -le 50) { 'orange' } else { 'vert' } } elseif ($v.__pct -ge 90) { 'rouge' } elseif ($v.__pct -ge 75) { 'orange' } else { 'vert' }
        return "<div class=""barre""><div class=""rempli $c"" style=""width:$([math]::Min(100,[math]::Round($v.__pct)))%""></div><span>$(E $v.Texte)</span></div>"
    }
    $s = Txt $v
    $c = if ($s.StartsWith('✔')) { 'vert' } elseif ($s.StartsWith('⚠')) { 'orange' } elseif ($s.StartsWith('✖')) { 'rouge' } else { '' }
    if ($c) { "<span class=""t$c"">$(E $s)</span>" } else { E $s }
}
function Exporter-Html([switch]$Partage) {
    $script:Masquer = [bool]$Partage
    trap { Add-Content $FichierLog "$(Get-Date) Export : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    Statut 'Création du rapport…'
    $h = New-Object System.Text.StringBuilder
    $al = if ($script:Alertes.Count) { ($script:Alertes | ForEach-Object { "<div class=""alerte $($_.Niveau)"">$(E $_.Msg)$(if (Conseil $_.Msg) { "<br><small>👉 $(E (Conseil $_.Msg))</small>" })</div>" }) -join '' } else { '<div class="alerte vert">✅ ' + (E 'Aucun problème détecté.') + '</div>' }
    [void]$h.Append("<section><h2>📋 $(E "Bilan : $((Verdict).Titre)")</h2>$al</section>")
    foreach ($nom in $NomsPages) {
        $blocs = $script:Pages[$nom]
        $extra = ''
        if ($nom -eq $P_Live -and $script:PC) {
            Lire-Capteurs -Update | Out-Null
            $rows = foreach ($t in 'Fan', 'Temperature', 'Control', 'Load', 'Clock', 'Power', 'Voltage') {
                foreach ($x in Capteurs $t) { "<tr><td>$(E $t)</td><td>$(E $x.Hw)</td><td>$(E $x.S.Name)</td><td>$(E (Format-Capteur $t ([double]$x.S.Value)))</td></tr>" }
            }
            $extra = "<table><tr><th>$(E 'Type')</th><th>$(E 'Composant')</th><th>$(E 'Capteur')</th><th>$(E 'Valeur')</th></tr>$($rows -join '')</table>"
        }
        if (-not $blocs.Count -and -not $extra) { continue }
        [void]$h.Append("<section><h2>$(E $nom)</h2>$extra")
        foreach ($b in $blocs) {
            [void]$h.Append("<h3>$(E $b.Titre)</h3>")
            switch ($b.Type) {
                'kv' { [void]$h.Append('<table class="kv">'); foreach ($k in $b.Data.Keys) { [void]$h.Append("<tr><th>$(E $k)</th><td>$(Cell-Html (Valeur-Export $k $b.Data[$k]))</td></tr>") }; [void]$h.Append('</table>') }
                'txt' { [void]$h.Append("<p>$(Cell-Html $b.Data)</p>") }
                'table' {
                    $rows = @($b.Data); if (-not $rows.Count) { [void]$h.Append("<p class='vide'>$(E 'Rien de détecté.')</p>"); break }
                    $cols = $rows[0].PSObject.Properties.Name
                    [void]$h.Append('<div class="scroll"><table><tr>' + (($cols | ForEach-Object { "<th>$(E $_)</th>" }) -join '') + '</tr>')
                    foreach ($r in $rows) { [void]$h.Append('<tr>' + (($cols | ForEach-Object { "<td>$(Cell-Html (Valeur-Export $_ $r.$_))</td>" }) -join '') + '</tr>') }
                    [void]$h.Append('</table></div>')
                }
            }
        }
        [void]$h.Append('</section>')
    }
    $css = 'body{margin:0;font-family:Segoe UI,Arial,sans-serif;background:#09090b;color:#fafafa}header{padding:26px 32px;background:#09090b;border-bottom:1px solid #27272a}header h1{margin:0}header p{margin:4px 0 0;color:#a1a1aa}main{max-width:1150px;margin:auto;padding:24px}section{background:#111113;border:1px solid #27272a;border-radius:12px;padding:16px 22px;margin-bottom:16px}h2{margin:0 0 8px}h3{color:#fafafa;font-size:14px;margin:16px 0 6px}table{width:100%;border-collapse:collapse;font-size:14px}th,td{text-align:left;padding:6px 10px;border-bottom:1px solid #27272a}th{color:#a1a1aa}.kv th{width:240px}.scroll{overflow-x:auto}.barre{position:relative;background:#27272a;border-radius:6px;height:18px;max-width:340px}.rempli{height:100%;border-radius:6px}.rempli.vert{background:#2f9e5f}.rempli.orange{background:#c98a1b}.rempli.rouge{background:#c23b3b}.barre span{position:absolute;inset:0;text-align:center;font-size:12px;line-height:18px}.tvert{color:#22c55e}.torange{color:#eab308}.trouge{color:#ef4444}.alerte{padding:9px 14px;border-radius:8px;margin-bottom:6px}.alerte.vert{background:#052e16}.alerte.orange{background:#422006}.alerte.rouge{background:#450a0a}.vide{color:#a1a1aa}@media print{body,header,section{background:#fff!important;color:#000!important}.alerte{border:1px solid #999;background:#fff!important}}'
    $html = "<!DOCTYPE html><html lang=""$($script:Langue)""><head><meta charset=""utf-8""><title>$(E "Diagnostic $env:COMPUTERNAME")</title><style>$css</style></head><body><header><h1>🔍 $(E "Diagnostic de $env:COMPUTERNAME")</h1><p>$(E $script:InfoPC) · $(Get-Date -Format 'dd/MM/yyyy HH:mm')</p></header><main>$($h.ToString())</main></body></html>"
    $nomRapport = if ($Partage) { 'partage' } else { $env:COMPUTERNAME }
    $f = Join-Path $DossRap ("Diagnostic_{0}_{1}.html" -f $nomRapport, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    [System.IO.File]::WriteAllText($f, $html, (New-Object System.Text.UTF8Encoding($true)))
    # Le rapport de batterie de Windows contient le nom du PC : pas dans la version à partager
    if (-not $Partage -and (Get-CimInstance Win32_Battery)) { powercfg /batteryreport /output (Join-Path $DossRap ("Batterie_{0}_{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm'))) | Out-Null }
    Statut "Rapport enregistré sur la clé : $f"
    Start-Process $f
}

# =====================================================================
#  ÉVÉNEMENTS
# =====================================================================
function Lancer-Analyse {
    if ($script:Fond) { return }
    # Pendant l'analyse, la sécurité des ventilateurs ne tourne pas : on les remet en automatique
    $timer.Stop(); Arreter-Stress -Annule; Arreter-TestGpu -Annule; Restaurer-Ventilos
    $Menu.Visibility = 'Hidden'; $BtnRescan.IsEnabled = $false; $BtnExport.IsEnabled = $false; $BtnCopier.IsEnabled = $false; $BtnRam.IsEnabled = $false
    $script:LiveTuiles = @{}; $script:LiveCapt = @{}; $script:Canvas = $null
    $Contenu.Children.Clear(); $TxtTitre.Text = T 'Analyse en cours…'
    $sp = Carte ''
    [void]$sp.Children.Add((TB 'Analyse complète du PC en cours, ça prend 20 à 40 secondes…' 15 $C.txt))
    $bar = Barre 0 $C.prim 420; $bar.IsIndeterminate = $true; $bar.HorizontalAlignment = 'Left'; $bar.Margin = '0,14,0,10'; [void]$sp.Children.Add($bar)
    $script:TxtEtape = TB 'Démarrage…' 13.5 $C.doux; [void]$sp.Children.Add($script:TxtEtape)
    [void](Demarrer-Fond '$null = Scan-Tout; @{ Pages = $script:Pages; Alertes = $script:Alertes; Portable = $script:Portable; InfoPC = $script:InfoPC }' { param($res) Finir-Analyse $res })
}
function Finir-Analyse($res) {
    $script:TxtEtape = $null
    if ($res) {
        $script:Pages = $res.Pages; $script:Alertes = $res.Alertes
        $script:Portable = $res.Portable; $script:InfoPC = $res.InfoPC
    }
    # Ventilateurs lus par le BIOS (HP / Dell)
    $script:FansWmi = @{}; Lire-FansWmi; $script:PollWmi = $script:FansWmi.Count -gt 0
    $script:HWiNFOVu = (Lire-FansHWiNFO) -gt 0

    # Proposer l'activation automatique des capteurs si quelque chose manque
    if (-not $script:DemandeFaite -and (-not (Trouver-LibLHM) -or -not (PawnIO-Installe))) {
        $script:DemandeFaite = $true
        $r = Demander ("Pour afficher la vitesse des ventilateurs et les températures en direct, l'appli doit installer 2 composants gratuits :`n`n• le module capteurs (gardé sur la clé, une seule fois)`n• le pilote PawnIO (petit pilote signé, sur ce PC)`n`nInternet est nécessaire la première fois.`n`nInstaller maintenant ?") 'Diagnostic PC - Capteurs'
        if ($r -eq 'Yes') {
            try { Activer-Capteurs }
            catch { Informer "Installation impossible : $($_.Exception.Message)" }
        }
    }
    Statut 'Chargement des capteurs (ventilateurs, températures)…'
    if (-not $script:PC) { Init-Capteurs }
    $TxtPc.Text = "$env:COMPUTERNAME`n$script:InfoPC"
    $Menu.Items.Clear()
    foreach ($p in $NomsPages) { [void]$Menu.Items.Add($p) }
    $Menu.Visibility = 'Visible'; $BtnRescan.IsEnabled = $true; $BtnExport.IsEnabled = $true; $BtnCopier.IsEnabled = $true; $BtnRam.IsEnabled = $true
    $Menu.SelectedIndex = 0
    $nb = $script:Alertes.Count
    Statut "Analyse terminée · $nb problème(s) détecté(s) · capteurs : $(if ($script:PC) { 'en direct' } else { 'module non installé' })"
    $timer.Start()
}

$Menu.Add_SelectionChanged({ if ($Menu.SelectedItem) { Afficher-Page $Menu.SelectedItem } })
$BtnCopier.Add_Click({
    try { [Windows.Clipboard]::SetText((Texte-Resume)); Statut 'Résumé copié : colle-le où tu veux avec Ctrl + V. Il ne contient ni numéro de série ni nom du PC.' }
    catch { Statut 'La copie a échoué, réessaie.' }
})
$BtnRescan.Add_Click({ Lancer-Analyse })
$BtnExport.Add_Click({ try {
        $r = Demander ("Vas-tu partager ce rapport ?`n`nOUI : je cache les numéros de série, les adresses réseau, le nom du PC et ton nom d'utilisateur.`nNON : rapport complet, à garder pour toi.") 'Exporter le rapport' 'YesNoCancel'
        if ($r -ne 'Cancel') { Exporter-Html -Partage:($r -eq 'Yes') }
    } catch { Informer "Erreur : $($_.Exception.Message)" } })
$BtnRam.Add_Click({
    $r = Demander ("Le test de la RAM de Windows va te proposer de REDÉMARRER le PC.`nLe test dure 10 à 20 minutes, puis le résultat s'affiche au retour sur Windows.`n`nContinuer ?") 'Test de la RAM'
    if ($r -eq 'Yes') { Start-Process mdsched.exe }
})

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(1500)
$timer.Add_Tick({
    if ($script:Stress) { Suivre-Stress }
    if ($script:TestGpu) { Suivre-TestGpu }
    if ($Menu.SelectedItem -in $P_Accueil, $P_Live) { Maj-Live }
    if ($Menu.SelectedItem -eq $P_Check) {
        $script:TickCk++
        if ($script:TickCk % 4 -eq 0) { $script:Refresh = $true; try { Afficher-Page $P_Check } catch { } finally { $script:Refresh = $false } }
    }
    # la sécurité des ventilateurs tourne sur toutes les pages
    if ($script:ControlesManuels.Count -and $Menu.SelectedItem -notin $P_Accueil, $P_Live) { try { Lire-Capteurs -Update | Out-Null; Verif-Securite } catch { } }
})

# Filet de sécurité : une erreur dans l'interface ne doit jamais fermer l'appli
$win.Dispatcher.Add_UnhandledException({
    param($s, $e)
    Add-Content $FichierLog "$(Get-Date) Interface : $($e.Exception | Out-String)"
    $e.Handled = $true
})

$win.Add_ContentRendered({ Lancer-Analyse })
$win.Add_Closed({ $timer.Stop(); $timerFond.Stop(); Arreter-Stress -Annule; Arreter-TestGpu -Annule; Restaurer-Ventilos; if ($script:Fond) { [void]$script:Fond.PS.BeginStop($null, $null) }; if ($script:PC) { try { $script:PC.Close() } catch {} } })

try {
    [void]$win.ShowDialog()
} catch {
    Add-Content $FichierLog "$(Get-Date) Fatal : $($_ | Out-String)"
    [System.Windows.Forms.MessageBox]::Show((T "Erreur : $($_.Exception.Message)`nDétails dans Rapports\erreurs.log"), (T 'Diagnostic PC')) | Out-Null
}
