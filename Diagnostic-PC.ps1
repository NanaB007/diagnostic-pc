#Requires -Version 5.1
<#
    DIAGNOSTIC PC - interface graphique portable (clé USB)
    Lancer via LANCER-DIAGNOSTIC.bat (droits administrateur demandés automatiquement).
#>

$Version = '10.3'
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
        foreach ($x in $j.textes) { $script:Textes[$x[0]] = $x[1] }
        $script:Motifs = @(foreach ($m in $j.motifs) { , @((New-Object regex $m[0]), $m[1]) })
        $script:UnMotif = New-Object regex (($j.motifs | ForEach-Object { "(?:$($_[0]))" }) -join '|')
    } catch { $script:Langue = 'fr'; $script:Textes = $null }   # fichier absent : l'appli reste en français
}
$VirguleDecimale = [Globalization.CultureInfo]::CurrentCulture.NumberFormat.NumberDecimalSeparator -eq ','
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
    # Windows réglé en français, appli en anglais : 12,5 GB devient 12.5 GB
    if ($VirguleDecimale) { $res = $res -creplace '(?<=\d),(?=\d+(?:$| ?(?:TB|GB|MB|KB|GHz|MHz|ms|°C|%|W\b|V\b)))', '.' }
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
# Une ligne de checklist : OK (✔), Warn (⚠), Bad (✖), Info (•) ou NV (non vérifié)
function Ligne-Etat($nom, $etat, $detail) {
    $txt = switch ($etat) { 'OK' { "✔ $detail" } 'Warn' { "⚠ $detail" } 'Bad' { "✖ $detail" } 'NV' { '• Non vérifié' } default { "• $detail" } }
    [pscustomobject]@{ 'Contrôle' = $nom; 'Résultat' = $txt }
}
# Une solution simple pour chaque problème (le premier motif trouvé gagne)
$Conseils = @(
    @{ Motif = 'PANNE IMMINENTE|santé MAUVAISE'; Page = 'P_Disk'
       Quoi = 'Le disque a détecté lui-même qu''il est en train de lâcher. Il peut s''arrêter d''un coup, avec tes fichiers dedans.'
       Texte = 'Copie tout de suite tes fichiers importants sur un autre disque, puis remplace ce disque.' }
    @{ Motif = 'santé « Attention »'; Page = 'P_Disk'
       Quoi = 'Le disque marche encore, mais il a relevé des anomalies. C''est parfois le début d''une panne.'
       Texte = 'Sauvegarde tes fichiers et refais une analyse dans quelques jours pour voir si ça s''aggrave.' }
    @{ Motif = '^SSD .* usé'; Page = 'P_Disk'
       Quoi = 'Un SSD s''use un peu à chaque écriture. Celui-ci a déjà beaucoup servi.'
       Texte = 'Le SSD approche de sa fin de vie prévue. Garde une sauvegarde à jour et prévois son remplacement.' }
    @{ Motif = '^Disque .* très chaud'; Page = 'P_Disk'
       Quoi = 'Un disque trop chaud ralentit pour se protéger, et il vieillit plus vite.'
       Texte = 'Vérifie que l''air circule bien autour du disque. Sur un SSD NVMe, un petit dissipateur aide beaucoup.' }
    @{ Motif = 'est plein à'; Page = 'P_Disk'
       Quoi = 'Quand un disque est presque plein, Windows ralentit et les mises à jour peuvent échouer.'
       Texte = 'Paramètres > Système > Stockage : supprime les fichiers temporaires, vide la corbeille et désinstalle ce qui ne sert plus.'
       Bouton = 'Ouvrir le réglage Stockage'; Ouvre = 'ms-settings:storagesense' }
    @{ Motif = '^RAM utilisée'; Page = 'P_Ram'
       Quoi = 'La RAM garde les programmes ouverts. Quand elle est pleine, le PC se sert du disque à la place et il rame.'
       Texte = 'Ferme les programmes inutiles (Ctrl + Maj + Échap montre les plus gourmands). Si ça revient souvent, ajoute de la RAM.'
       Bouton = 'Voir les programmes ouverts'; Ouvre = 'taskmgr.exe' }
    @{ Motif = 'Carte graphique en erreur'; Page = 'P_Gpu'
       Quoi = 'Windows n''arrive pas à utiliser la carte graphique correctement. Les jeux et l''affichage peuvent être lents ou planter.'
       Texte = 'Réinstalle le pilote depuis le site de NVIDIA, AMD ou Intel, puis redémarre le PC.' }
    @{ Motif = 'pilote\(s\)'; Page = 'P_Peri'
       Quoi = 'Un pilote est le petit programme qui permet à Windows d''utiliser une pièce du PC. Sans lui, cette pièce marche mal ou pas du tout.'
       Texte = 'Installe les pilotes proposés par le fabricant de ton PC ou de ta carte mère. Le bouton ouvre la recherche pour ton modèle.'
       Bouton = 'Chercher mes pilotes'; Ouvre = 'pilotes' }
    @{ Motif = 'Batterie usée'; Page = 'P_Bat'
       Quoi = 'Une batterie perd de la capacité avec le temps. Celle-ci tient beaucoup moins longtemps qu''au début.'
       Texte = 'L''autonomie a beaucoup baissé. La batterie peut être remplacée ; si elle gonfle, n''utilise plus le PC.' }
    @{ Motif = 'pas activé'; Page = 'P_Sec'
       Quoi = 'Windows n''a pas de licence reconnue. Le PC marche, mais certains réglages sont bloqués.'
       Texte = 'Paramètres > Système > Activation : entre ta clé ou connecte le compte Microsoft lié à ta licence.'
       Bouton = 'Ouvrir l''activation'; Ouvre = 'ms-settings:activation' }
    @{ Motif = 'Pare-feu'; Page = 'P_Sec'
       Quoi = 'Le pare-feu bloque les connexions non voulues venant du réseau. Sans lui, le PC est plus exposé.'
       Texte = 'Ouvre « Sécurité Windows » > Pare-feu et protection du réseau, et active-le pour chaque réseau.'
       Bouton = 'Ouvrir Sécurité Windows'; Ouvre = 'windowsdefender:' }
    @{ Motif = '(processeur|graphique) est à'; Page = 'P_Live'
       Quoi = 'Le PC est trop chaud en ce moment. Il va ralentir, et peut s''éteindre pour se protéger.'
       Texte = 'Ferme les programmes lourds, enlève la poussière et vérifie que les ventilateurs tournent.' }
    @{ Motif = 'antivirus|Antivirus'; Page = 'P_Sec'
       Quoi = 'L''antivirus surveille les fichiers et bloque les virus. En ce moment, rien ne protège le PC.'
       Texte = 'Ouvre « Sécurité Windows » et active la protection en temps réel (gratuite et déjà installée).'
       Bouton = 'Ouvrir Sécurité Windows'; Ouvre = 'windowsdefender:' }
    @{ Motif = 'arrêts brutaux'; Page = 'P_Sec'
       Quoi = 'Le PC s''est éteint ou a planté tout seul plusieurs fois. Les causes courantes sont la chaleur, la RAM, un pilote ou l''alimentation.'
       Texte = 'Regarde les plantages dans « Sécurité & santé », puis lance le test de la RAM et le test de refroidissement.' }
    @{ Motif = 'Aucune mise à jour'; Page = 'P_Sec'
       Quoi = 'Les mises à jour corrigent des failles de sécurité et des bugs. Sans elles, le PC devient moins sûr.'
       Texte = 'Paramètres > Windows Update > Rechercher des mises à jour.'
       Bouton = 'Ouvrir Windows Update'; Ouvre = 'ms-settings:windowsupdate' }
    @{ Motif = '^Carte graphique .* chaude'; Page = 'P_Outils'
       Quoi = 'Pendant le test, la carte graphique est montée haut en température. En jeu, elle peut ralentir pour se protéger.'
       Texte = 'Ventile mieux le boîtier et enlève la poussière de la carte graphique. Vérifie que ses ventilateurs tournent.' }
    @{ Motif = '^Disque lent'; Page = 'P_Outils'
       Quoi = 'Le disque lit les fichiers lentement. Windows, les jeux et les programmes mettent plus de temps à s''ouvrir.'
       Texte = 'Ferme les logiciels qui utilisent le disque et recommence. S''il reste lent, sauvegarde tes fichiers et envisage un SSD.' }
    @{ Motif = 'Refroidissement'; Page = 'P_Outils'
       Quoi = 'En plein effort, le processeur chauffe trop. En jeu ou en montage, le PC peut ralentir ou s''éteindre.'
       Texte = 'Enlève la poussière et dégage les aérations. Si rien ne change, la pâte thermique est peut-être à refaire.' }
)
function Fiche-Conseil($msg) { foreach ($x in $Conseils) { if ($msg -match $x.Motif) { return $x } } }
function Conseil($msg) { (Fiche-Conseil $msg).Texte }
# Ce qui chauffe en ce moment, en plus des alertes de l'analyse
function Alertes-Toutes {
    foreach ($a in $script:Alertes) { $a }
    $tc = Temp-Cpu; $tg = Temp-Gpu
    if ($null -ne $tc -and $tc -ge 90) { [pscustomobject]@{ Niveau = 'rouge'; Msg = 'Le processeur est à {0:N0} °C.' -f $tc } }
    if ($null -ne $tg -and $tg -ge 88) { [pscustomobject]@{ Niveau = 'rouge'; Msg = 'La carte graphique est à {0:N0} °C.' -f $tg } }
}
# Le bilan suit la checklist : sans analyse, ou avec un contrôle important non vérifié, il ne dit jamais « Bon état »
function Verdict {
    $toutes = @(Alertes-Toutes)
    $graves = @($toutes | Where-Object { $_.Niveau -eq 'rouge' }).Count
    $autres = $toutes.Count - $graves
    $lignes = @($script:Pages[$P_Check] | ForEach-Object { $_.Data } | Where-Object { $_.'Contrôle' })
    $nv = @($lignes | Where-Object { $_.'Résultat' -like '• Non vérifié*' } | ForEach-Object { $_.'Contrôle' })
    if ($graves) { return [pscustomobject]@{ Niveau = 'rouge'; Titre = 'Problème à régler'; Detail = "$graves problème(s) important(s), $autres point(s) à surveiller" } }
    if ($autres) { return [pscustomobject]@{ Niveau = 'orange'; Titre = 'À surveiller'; Detail = "$autres point(s) à surveiller, rien de grave" } }
    if (-not $lignes.Count) { return [pscustomobject]@{ Niveau = 'doux'; Titre = 'Analyse incomplète'; Detail = 'L''analyse n''a pas pu se terminer. Relance-la.' } }
    if ($nv.Count) { return [pscustomobject]@{ Niveau = 'doux'; Titre = 'Analyse incomplète'; Detail = "Aucun problème trouvé, mais $($nv.Count) contrôle(s) non vérifié(s) (voir la checklist)" } }
    [pscustomobject]@{ Niveau = 'vert'; Titre = 'Bon état'; Detail = 'Aucun problème détecté' }
}
# Évolution : compare l'analyse du jour à la dernière faite un autre jour sur ce PC
function Comparer-Mesures($avant, $apres) {
    function Ecart($nom, $a, $b, $unite, $mieuxHaut, $seuil = 1) {
        if ($a -isnot [ValueType] -or $b -isnot [ValueType]) { return }   # pas de batterie, par exemple
        $diff = [math]::Round([double]$b - [double]$a)
        $txt = if ($diff -eq 0) { 'Stable' } else { '{0}{1}{2}' -f $(if ($diff -gt 0) { '+' } else { '' }), $diff, $unite }
        $bon = ($diff -gt 0) -eq $mieuxHaut
        [pscustomobject]@{ 'Mesure' = $nom; 'Avant' = "$([math]::Round([double]$a))$unite"; 'Maintenant' = "$([math]::Round([double]$b))$unite"
            'Évolution' = $(if ($diff -eq 0 -or $bon) { OK $txt } elseif ([math]::Abs($diff) -lt $seuil) { $txt } else { Warn $txt }) }
    }
    Ecart 'Santé de la batterie' $avant.Batterie $apres.Batterie ' %' $true
    Ecart 'Espace libre (Windows)' $avant.Libre $apres.Libre ' %' $true 3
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
    $script:IdPC = $id; if ($Partage) { $Partage.IdPC = $id }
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
# « Modèle (taille, lettres) » du disque visé par une alerte SMART
function Nommer-Disque([string]$instance, $disques, $lettres) {
    $d = $disques | Where-Object { $_.PNPDeviceID -and $instance -like "$([WildcardPattern]::Escape($_.PNPDeviceID))*" } | Select-Object -First 1
    if (-not $d) { return 'un disque non identifié' }
    $l = $lettres["$($d.Index)"]
    "le disque $("$($d.Model)".Trim()) ($(Taille $d.Size)$(if ($l) { ", $l" }))"
}
# Traduit un appareil en erreur en mots simples : quelle pièce, quelle marque, quoi faire
function Decrire-Peripherique($p) {
    $ids = "$($p.PNPDeviceID) $($p.HardwareID -join ' ') $($p.CompatibleID -join ' ')"
    $marque = '-'
    foreach ($m in @('VEN_1022|VEN_1002|VID_1022', 'AMD'), @('VEN_8086|VID_8087', 'Intel'), @('VEN_10EC|VID_0BDA', 'Realtek'), @('VEN_14C3|VID_0E8D', 'MediaTek'), @('VEN_14E4|VID_0A5C', 'Broadcom'),
        @('VEN_10DE', 'NVIDIA'), @('VEN_168C|VEN_17CB|VID_0CF3', 'Qualcomm'), @('VEN_1B21|VID_174C', 'ASMedia'), @('VID_0A12', 'CSR'), @('VID_0B05', 'ASUS')) { if ($ids -match $m[0]) { $marque = $m[1]; break } }
    $piece, $famille = if ($p.PNPClass -eq 'Bluetooth' -or $p.Name -match 'Bluetooth') { 'Bluetooth', 'Bluetooth' }
        elseif ($ids -match 'CC_0280') { 'Carte Wi-Fi', 'Wi-Fi' }
        elseif ($ids -match 'CC_02') { 'Carte réseau', 'réseau' }
        elseif ($ids -match 'CC_03') { 'Carte graphique', 'carte graphique' }
        elseif ($ids -match 'CC_04') { 'Son (audio)', 'son' }
        elseif ($ids -match 'CC_0C03') { 'Ports USB', 'chipset' }
        elseif ($ids -match 'CC_01') { 'Contrôleur de disque', 'disque' }
        elseif ($ids -match '^(PCI|ACPI)\\') { 'Pièce de la carte mère (chipset)', 'chipset' }
        elseif ($ids -match '^(USB|HID)\\') { 'Appareil USB', 'USB' }
        else { 'Appareil non reconnu', 'autre' }
    [pscustomobject]@{ Piece = $piece; Famille = $famille; Marque = $marque; Nom = "$($p.Name)".Trim() }
}
function Texte-Code([int]$code) {
    switch ($code) {
        10 { 'ne démarre pas' } 14 { 'attend un redémarrage du PC' } 28 { 'pilote manquant' } 31 { 'pilote qui ne se charge pas' } 39 { 'pilote abîmé ou absent' }
        43 { 'arrêté après une erreur' } 45 { 'débranché' } 52 { 'pilote refusé par Windows' } default { 'problème de pilote' }
    }
}
function Solution-Pilote($famille, [int]$code) {
    if ($code -eq 14) { return 'Redémarre le PC.' }
    switch ($famille) {
        'chipset'   { 'Installe le pilote « chipset » du fabricant de la carte mère.' }
        'Wi-Fi'     { 'Installe le pilote Wi-Fi du fabricant du PC ou de la carte mère.' }
        'Bluetooth' { 'Installe le pilote Bluetooth. Si c''est une clé USB Bluetooth, débranche-la puis rebranche-la.' }
        'USB'       { 'Débranche l''appareil, rebranche-le sur une autre prise, puis cherche son pilote.' }
        'carte graphique' { 'Installe le pilote depuis le site de NVIDIA, AMD ou Intel.' }
        default     { 'Cherche le pilote sur le site du fabricant du PC ou de la carte mère.' }
    }
}
# Vitesse écrite dans la référence d'une barrette de RAM (6400 Series, F5-6000J…, CMK…B6000C36, KF560C36)
function Vitesse-Annoncee([string]$type, [string]$ref) {
    if ($ref -match '^KF[45](\d\d)[CS]') { return [int]$Matches[1] * 100 }
    $connues = if ($type -eq 'DDR5') { 5200, 5600, 6000, 6200, 6400, 6600, 6800, 7000, 7200, 7600, 7800, 8000, 8200, 8400 } elseif ($type -eq 'DDR4') { 2666, 2933, 3000, 3200, 3333, 3466, 3600, 3733, 3800, 4000, 4133, 4266, 4400 } else { @() }
    foreach ($m in [regex]::Matches($ref, '(?<!\d)\d{4}(?!\d)')) { if ([int]$m.Value -in $connues) { return [int]$m.Value } }
}
# Fréquence de chaque écran : actuelle, et la plus haute que Windows propose dans la même définition
function Lire-Frequences {
    if (-not ('DiagEcrans' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class DiagEcrans {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Nom; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Texte; public int Etat; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Cle; }
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct DM { [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Nom; public short a, b, Taille, d; public int e, X, Y, f, g; public short h, i, j, k, l; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Forme; public short m; public int Bits, L, H, Drapeaux, Hz, n, o, p, q, r, s, t, u; }
  [DllImport("user32", CharSet=CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string n, uint i, ref DD d, uint f);
  [DllImport("user32", CharSet=CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string n, int i, ref DM m);
  public class Ecran { public string Id; public int L, H, Hz, HzMax; }
  public static List<Ecran> Lister() {
    var res = new List<Ecran>(); var c = new DD(); c.cb = Marshal.SizeOf(typeof(DD));
    for (uint i = 0; EnumDisplayDevicesW(null, i, ref c, 0); i++) {
      if ((c.Etat & 1) == 0) continue;
      var m = new DM(); m.Taille = (short)Marshal.SizeOf(typeof(DM));
      if (!EnumDisplaySettingsW(c.Nom, -1, ref m)) continue;
      var e = new Ecran { L = m.L, H = m.H, Hz = m.Hz, HzMax = m.Hz };
      var x = new DM(); x.Taille = m.Taille;
      for (int k = 0; EnumDisplaySettingsW(c.Nom, k, ref x); k++) if (x.L == e.L && x.H == e.H && (x.Drapeaux & 2) == 0 && x.Hz > e.HzMax) e.HzMax = x.Hz;
      var o = new DD(); o.cb = c.cb; if (EnumDisplayDevicesW(c.Nom, 0, ref o, 0)) { var z = (o.Id ?? "").Split('\\'); e.Id = z.Length > 1 ? z[1] : ""; }
      res.Add(e);
    }
    return res;
  }
}
'@
    }
    [DiagEcrans]::Lister()
}
# Place du disque que Windows ne montre pas : Linux en double démarrage, partition sans lettre, place vide
function Autres-Systemes($partitions, $disques) {
    $linux = '0fc63daf-8483-4772-8e79-3d69d8477de4|0657fd6d-a4ab-43c4-84e5-0933c84b4f4f|4f68bce3-e8cd-4db1-96e7-fbcaf984b709|933ac7e1-2eb4-4f13-b844-0e14e2aef915|ca7d7ccb-63ed-4c53-861c-1742536059cc|e6d6d379-f507-44c2-a23c-238f2a3df928'
    foreach ($x in $partitions) {
        if ("$($x.GptType)" -match $linux -or $x.MbrType -in 130, 131, 142) { [pscustomobject]@{ Genre = 'linux'; Disque = $x.DiskNumber; Taille = [double]$x.Size } }
        elseif (-not "$($x.DriveLetter)".Trim([char]0, ' ') -and "$($x.GptType)" -match 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7' -and $x.Size -ge 20GB) { [pscustomobject]@{ Genre = 'cachee'; Disque = $x.DiskNumber; Taille = [double]$x.Size } }
    }
    foreach ($x in $disques) { if ($x.LargestFreeExtent -ge 5GB) { [pscustomobject]@{ Genre = 'vide'; Disque = $x.Number; Taille = [double]$x.LargestFreeExtent } } }
}
function Expliquer-Source([string]$nom) {
    switch -Regex ($nom) {
        'DistributedCOM'       { 'Message interne de Windows. Très courant et sans gravité.'; break }
        '^BTH'                 { 'Bluetooth : pilote absent, ou appareil mal relié.'; break }
        'Service Control'      { 'Un programme de fond n''a pas démarré ou s''est arrêté.'; break }
        'volsnap'              { 'Points de restauration : souvent un manque de place.'; break }
        'volmgr'               { 'Gestion des disques, souvent après un arrêt brutal.'; break }
        'WindowsUpdate'        { 'Une mise à jour n''a pas pu s''installer. Relance Windows Update.'; break }
        'Kernel-Power|EventLog' { 'Le PC s''est éteint sans passer par « Arrêter ».'; break }
        '^(disk|Ntfs|storahci|stornvme)' { 'Erreur de disque. À surveiller : garde une sauvegarde.'; break }
        'WHEA'                 { 'Erreur signalée par le matériel (processeur, RAM ou carte mère).'; break }
        'DNS|Dhcp|Tcpip|Netwtw' { 'Problème de réseau, souvent passager.'; break }
        'Display|nvlddmkm|amdkmdag|amdwddmg' { 'La carte graphique ou son pilote a eu un raté.'; break }
        'TPM'                  { 'Puce de sécurité du PC. Souvent sans gravité.'; break }
        default                { 'Message de Windows ou d''un programme.' }
    }
}
function Expliquer-Controle([string]$nom) {
    switch ($nom) {
        'Windows activé'              { 'Windows a une licence valable.' }
        'Antivirus'                   { 'Bloque les virus et les programmes dangereux.' }
        'Pare-feu'                    { 'Bloque les connexions non voulues.' }
        'Santé des disques'           { 'L''avis de Windows sur l''état de tes disques.' }
        'Prédiction de panne (SMART)' { 'Le disque prévient lui-même s''il va lâcher.' }
        'Mémoire RAM'                 { 'La place pour les programmes ouverts. Presque pleine, le PC rame.' }
        'Espace libre (Windows)'      { 'Windows a besoin de place pour bien marcher.' }
        'Pilotes'                     { 'Les petits programmes qui font marcher chaque pièce du PC.' }
        'Plantages (30 jours)'        { 'Écrans bleus et arrêts d''un coup.' }
        'Mises à jour Windows'        { 'Elles corrigent des failles et des bugs.' }
        'Wi-Fi / réseau'              { 'Le PC arrive à aller sur internet.' }
        'Batterie'                    { 'Ce qu''il reste de sa capacité du début.' }
        'Température CPU'             { 'Chaleur du processeur. Normal sous 85 °C.' }
        'Température GPU'             { 'Chaleur de la carte graphique. Normal sous 80 °C.' }
        'Ventilateur'                 { 'Il évacue la chaleur. À l''arrêt quand le PC est froid, c''est normal.' }
        'Charge CPU'                  { 'Ce que le processeur est en train de faire.' }
        default                       { '' }
    }
}
function Avec-Explication($rows) { foreach ($x in $rows) { [pscustomobject]@{ 'Contrôle' = $x.'Contrôle'; 'Résultat' = $x.'Résultat'; 'C''est quoi ?' = (Expliquer-Controle $x.'Contrôle') } } }
# État d'un antivirus d'après Windows : le chiffre du milieu de productState vaut 1 quand la protection est active
function Antivirus-Actif($etat) { ((([int64]$etat) -shr 12) -band 0xF) -eq 1 }
function Scan-Tout {
    # Si une commande plante (info absente sur ce PC), on note l'erreur et on passe à la suite
    trap { Add-Content $FichierLog "$(Get-Date) Scan : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $script:Pages = [ordered]@{}
    foreach ($p in $NomsPages) { $script:Pages[$p] = New-Object System.Collections.ArrayList }
    $script:Alertes.Clear()
    # Partagé avec la fenêtre : si une étape bloque, elle peut afficher ce qui est déjà prêt
    if ($Partage) { $Partage.Pages = $script:Pages; $Partage.Alertes = $script:Alertes }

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
    if ($Partage) { $Partage.Portable = $portable; $Partage.InfoPC = $script:InfoPC }

    $astuces = New-Object System.Collections.ArrayList
    $autres = @(Autres-Systemes @(Get-Partition) @(Get-Disk))
    $linux = @($autres | Where-Object { $_.Genre -eq 'linux' })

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
    # RAM bridée : fréquent sur un PC fixe où le profil EXPO / XMP n'a jamais été activé
    $annoncee = ($barrettes | ForEach-Object { Vitesse-Annoncee $typeRam "$($_.PartNumber)" } | Measure-Object -Minimum).Minimum
    if (-not $portable -and $annoncee -and $vitRam -and $annoncee -ge $vitRam + 200) {
        [void]$astuces.Add([pscustomobject]@{ 'Réglage' = "RAM à $vitRam MT/s au lieu de $annoncee"; 'C''est quoi ?' = 'D''après sa référence, ta RAM peut aller plus vite. Certains jeux y gagnent un peu de fluidité.'
            'Que faire ?' = 'Dans le BIOS, active EXPO (AMD) ou XMP (Intel). Si le PC devient instable, remets comme avant.' })
    }
    TabB $P_Ram 'Barrettes installées' ($barrettes | ForEach-Object {
        [pscustomobject]@{
            'Emplacement' = "$(Txt $_.DeviceLocator)$(if ("$($_.BankLabel)".Trim()) { " ($("$($_.BankLabel)".Trim()))" })"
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
        if ($g.ConfigManagerErrorCode -notin $null, 0, 22) { Alerte 'rouge' "Carte graphique en erreur : $($g.Name)" }
        KVB $P_Gpu $g.Name ([ordered]@{
            'Marque'           = Txt $g.AdapterCompatibility
            'Modèle'           = Txt $g.Name
            'Mémoire vidéo'    = Taille $mem
            'Version pilote'   = Txt $g.DriverVersion
            'Date du pilote'   = $(if ($g.DriverDate) { $g.DriverDate.ToString('dd/MM/yyyy') } else { '-' })
            'Affichage actuel' = $(if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution) x $($g.CurrentVerticalResolution) à $($g.CurrentRefreshRate) Hz" } else { 'Aucun écran sur cette carte' })
            'État'             = $(if ($g.ConfigManagerErrorCode -eq 22) { 'Désactivée dans Windows' } elseif ($g.Status -eq 'OK') { OK 'Fonctionne' } else { Bad $g.Status })
        })
    }
    $marquesEcran = @{ SAM = 'Samsung'; AUO = 'AU Optronics'; BOE = 'BOE'; LGD = 'LG Display'; GSM = 'LG'; DEL = 'Dell'; ACR = 'Acer'; AOC = 'AOC'; HWP = 'HP'; LEN = 'Lenovo'; CMN = 'Innolux'; SHP = 'Sharp'; IVO = 'InfoVision'; BNQ = 'BenQ'; PHL = 'Philips'; AUS = 'ASUS'; MSI = 'MSI'; VSC = 'ViewSonic'; IVM = 'iiyama'; SNY = 'Sony'; NCP = 'Najing CEC'; CSO = 'CSOT'; HKC = 'HKC'; GBT = 'Gigabyte'; XMI = 'Xiaomi' }
    $params = @{}
    Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBasicDisplayParams | ForEach-Object { $params[$_.InstanceName] = $_ }
    $frequences = @(Lire-Frequences)
    $ecrans = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID | ForEach-Object {
        $idEcran = ("$($_.InstanceName)" -split '\\')[1]
        $fq = $frequences | Where-Object { $_.Id -and $_.Id -eq $idEcran } | Select-Object -First 1
        $code = (-join ($_.ManufacturerName | Where-Object { $_ } | ForEach-Object { [char]$_ })).Trim()
        $nom  = (-join ($_.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ })).Trim()
        $pp   = $params[$_.InstanceName]
        $diag = if ($pp.MaxHorizontalImageSize) { '{0:N1}"' -f ([math]::Sqrt([math]::Pow($pp.MaxHorizontalImageSize, 2) + [math]::Pow($pp.MaxVerticalImageSize, 2)) / 2.54) } else { '-' }
        if ($fq -and $fq.HzMax -ge $fq.Hz + 10) {
            [void]$astuces.Add([pscustomobject]@{ 'Réglage' = "Écran $nom à $($fq.Hz) Hz au lieu de $($fq.HzMax)"; 'C''est quoi ?' = 'Les Hz sont le nombre d''images par seconde de l''écran. Plus il y en a, plus les mouvements sont fluides.'
                'Que faire ?' = "Paramètres > Système > Affichage > Affichage avancé : choisis $($fq.HzMax) Hz." })
        }
        [pscustomobject]@{
            'Marque'   = $(if ($marquesEcran[$code]) { $marquesEcran[$code] } else { $code })
            'Modèle'   = $(if ($nom) { $nom } else { 'Écran intégré' })
            'Taille'   = $diag
            'Fréquence' = $(if ($fq) { "$($fq.Hz) Hz$(if ($fq.HzMax -ge $fq.Hz + 10) { " (peut monter à $($fq.HzMax) Hz)" })" } else { '-' })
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
    $txtSecure = if ($secure) { OK 'Activé' } elseif ($secure -eq $false) { $(if ($linux.Count) { 'Désactivé. Ne l''active pas sans vérifier : ton Linux pourrait ne plus démarrer' } else { 'Désactivé. Demandé par certains jeux, comme Valorant' }) } else { '-' }
    KVB $P_Mb 'BIOS / UEFI' ([ordered]@{
        'Fabricant'         = Txt $bios.Manufacturer
        'Version'           = Txt $bios.SMBIOSBIOSVersion
        'Date'              = $(if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('dd/MM/yyyy') } else { '-' })
        'Mode de démarrage' = $(if ($null -ne $secure) { 'UEFI' } else { 'BIOS (Legacy) / inconnu' })
        'Secure Boot'       = $txtSecure
    })
    KVB $P_Mb 'Ordinateur' ([ordered]@{
        'Fabricant'      = Txt $cs.Manufacturer
        'Modèle'         = Txt $cs.Model
        'Type'           = $(if ($portable) { 'PC portable' } else { 'PC fixe' })
        'N° de série PC' = Txt $bios.SerialNumber
    })

    # ---------------- Stockage
    Statut 'Analyse des disques (santé SMART)…'
    # Numéro du disque -> lettres (C:, D:), pour dire de QUEL disque on parle
    $lettres = @{}
    foreach ($x in Get-Partition | Where-Object { "$($_.DriveLetter)".Trim([char]0, ' ') }) { $lettres["$($x.DiskNumber)"] = "$($lettres["$($x.DiskNumber)"]) $($x.DriveLetter):".Trim() }
    $predictions = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus)
    $pannes = @($predictions | Where-Object { $_.PredictFailure } | ForEach-Object { Nommer-Disque $_.InstanceName @(Get-CimInstance Win32_DiskDrive) $lettres })
    foreach ($x in $pannes) { Alerte 'rouge' "PANNE IMMINENTE annoncée par $x. Sauvegarde tes fichiers !" }
    $disquesResume = @(); $usures = @()
    $disquesLus = @(Get-PhysicalDisk | Sort-Object DeviceId)
    foreach ($d in $disquesLus) {
        $nomD = "$($d.FriendlyName)$(if ($lettres["$($d.DeviceId)"]) { " ($($lettres["$($d.DeviceId)"]))" })"
        $r = $d | Get-StorageReliabilityCounter
        $sante = switch ($d.HealthStatus) {
            'Healthy'   { OK 'Bonne' }
            'Warning'   { Warn 'Attention'; Alerte 'orange' "Disque $nomD : santé « Attention »." }
            'Unhealthy' { Bad 'Mauvaise'; Alerte 'rouge' "Disque $nomD : santé MAUVAISE, sauvegarde tes fichiers !" }
            default     { Txt $d.HealthStatus }
        }
        $temp = '-'
        if ($r.Temperature) {
            $temp = "$($r.Temperature) °C"
            $chaud = if ($d.BusType -eq 'NVMe') { 75 } else { 65 }   # un SSD NVMe supporte plus de chaleur
            if ($r.Temperature -ge $chaud) { $temp = Bad $temp; Alerte 'orange' "Disque $nomD très chaud : $($r.Temperature) °C." }
            elseif ($r.Temperature -ge $chaud - 10) { $temp = Warn $temp } else { $temp = OK $temp }
        }
        $usure = '-'
        $externe = $d.BusType -in 'USB', 'SD', 'MMC'   # une clé USB ne connaît pas son usure
        if ($null -ne $r.Wear -and -not $externe) {
            $usures += @{ Nom = "$($d.FriendlyName)"; Val = [double]$r.Wear }
            $usure = Pct $r.Wear "$($r.Wear) % (100 % = fin de vie)"
            if ($r.Wear -ge 80) { Alerte 'orange' "SSD $nomD usé à $($r.Wear) %." }
        }
        $type = switch ($d.MediaType) { 'SSD' { 'SSD' } 'HDD' { 'Disque dur (HDD)' } default { $(if ($externe) { 'Clé USB ou disque externe' } else { 'Inconnu' }) } }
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
        if ($_.DriveType -eq 3 -and $pct -ge 90) { Alerte $(if ($pct -ge 95 -and $_.DeviceID -eq $env:SystemDrive) { 'rouge' } else { 'orange' }) ('Le lecteur {0} est plein à {1:N0} %.' -f $_.DeviceID, $pct) }
        [pscustomobject]@{
            'Lecteur' = "$($_.DeviceID) $($_.VolumeName)"
            'Type'    = $(if ($_.DriveType -eq 2) { 'Amovible (USB)' } else { 'Interne' })
            'Format'  = Txt $_.FileSystem
            'Taille'  = Taille $_.Size
            'Libre'   = Taille $_.FreeSpace
            'Rempli'  = Pct $pct ('{0:N0} %' -f $pct)
        }
    })

    if ($autres.Count) {
        TabB $P_Disk 'Place que Windows ne montre pas' ($autres | Group-Object Genre, Disque | ForEach-Object {
            $g = $_.Group[0]
            [pscustomobject]@{ 'Quoi' = $(switch ($g.Genre) { 'linux' { 'Linux (double démarrage)' } 'cachee' { 'Partition sans lettre' } default { 'Place vide' } })
                'Taille' = Taille ($_.Group | Measure-Object Taille -Sum).Sum
                'C''est quoi ?' = $(switch ($g.Genre) { 'linux' { 'Un autre système est installé ici. C''est normal : ne formate pas cette place.' } 'cachee' { 'Peut contenir un autre Windows ou des fichiers. Ne la formate pas sans vérifier.' } default { 'Pas encore utilisée. Tu peux en faire un nouveau lecteur dans la Gestion des disques.' } }) }
        })
    }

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
    $pbs = @($pnp | Where-Object { $_.ConfigManagerErrorCode -notin $null, 0, 22, 24, 45 } | ForEach-Object { $q = Decrire-Peripherique $_; $q | Add-Member Code ([int]$_.ConfigManagerErrorCode); $q })
    if ($pbs.Count) {
        $familles = @($pbs | Group-Object Famille | Sort-Object Count -Descending | ForEach-Object { $_.Name })
        Alerte 'orange' "$($pbs.Count) pilote(s) manquant(s) ou en erreur : $($familles -join ', ')."
        # Les appareils identiques sont regroupés, avec des mots simples plutôt qu'un numéro d'erreur
        TabB $P_Peri 'Pilotes à installer ou à réparer' ($pbs | Group-Object Piece, Marque, Code | Sort-Object Count -Descending | ForEach-Object {
            $g = $_.Group[0]
            [pscustomobject]@{ 'Appareil' = "$($g.Piece)$(if ($_.Count -gt 1) { " × $($_.Count)" })"; 'Marque' = $g.Marque
                'Problème' = Bad "$(Texte-Code $g.Code) (code $($g.Code))"; 'Que faire ?' = Solution-Pilote $g.Famille $g.Code }
        })
    }
    elseif ($pnp.Count) { TxtB $P_Peri 'Pilotes' (OK 'Aucun problème de pilote.') } else { TxtB $P_Peri 'Pilotes' 'Non vérifié' }
    # Code 22 : désactivé par quelqu'un, ce n'est pas une panne
    $coupes = @($pnp | Where-Object { $_.ConfigManagerErrorCode -eq 22 })
    if ($coupes.Count) { TabB $P_Peri 'Périphériques désactivés dans Windows' ($coupes | ForEach-Object { [pscustomobject]@{ 'Périphérique' = Txt $_.Name; 'Catégorie' = Txt $_.PNPClass } }) }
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
    $avLu = $true; $av = @()
    try { $av = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop) } catch { $avLu = $false }
    $avActifs = @($av | Where-Object { Antivirus-Actif $_.productState })
    $avNoms = (@($(if ($avActifs.Count) { $avActifs } else { $av })).displayName | Select-Object -Unique) -join ', '
    $profils = @(Get-NetFirewallProfile)
    $fw = @($profils | Where-Object { "$($_.Enabled)" -eq 'True' })
    # Une suite de sécurité (Norton, Bitdefender…) peut remplacer le pare-feu de Windows
    $autreFw = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName FirewallProduct | Where-Object { Antivirus-Actif $_.productState })
    $etatFw = if ($autreFw.Count) { 'OK' } elseif (-not $profils.Count) { 'NV' } elseif ($fw.Count -eq $profils.Count) { 'OK' } elseif ($fw.Count) { 'Warn' } else { 'Bad' }
    $tpm = Get-Tpm
    $tpmVer = (Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm).SpecVersion
    $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive
    if ($avLu -and -not $av.Count) { Alerte 'rouge' 'Aucun antivirus détecté.' }
    elseif ($avLu -and -not $avActifs.Count) { Alerte 'rouge' "Antivirus désactivé : $avNoms." }
    if ($etatFw -eq 'Bad') { Alerte 'rouge' 'Pare-feu désactivé.' } elseif ($etatFw -eq 'Warn') { Alerte 'orange' 'Pare-feu activé seulement en partie.' }
    KVB $P_Sec 'Sécurité' ([ordered]@{
        'Windows'          = "$($os.Caption) ($($os.OSArchitecture)) - build $($os.BuildNumber)"
        'Activation'       = $activ
        'Antivirus'        = $(if (-not $avLu) { 'Non vérifié' } elseif ($avActifs.Count) { OK $avNoms } elseif ($av.Count) { Bad "$avNoms (désactivé)" } else { Bad 'Aucun' })
        'Pare-feu'         = $(switch ($etatFw) { 'OK' { OK $(if ($autreFw.Count) { "$($autreFw[0].displayName)" } else { 'Activé' }) } 'Warn' { Warn "Partiel ($($fw.Count)/3 profils)" } 'Bad' { Bad 'Désactivé' } default { 'Non vérifié' } })
        'Puce TPM'         = $(if ($tpm.TpmPresent) { OK ("Présente" + $(if ($tpmVer) { " (v$(($tpmVer -split ',')[0].Trim()))" })) } else { Warn 'Absente / désactivée' })
        'Secure Boot'      = $txtSecure
        'BitLocker (C:)'   = $(if ($bl.ProtectionStatus -eq 'On') { OK 'Disque chiffré' } elseif ($bl) { 'Non chiffré' } else { '-' })
    })
    $depuis7  = (Get-Date).AddDays(-7)
    $depuis30 = (Get-Date).AddDays(-30)
    $journalLu = [bool](Get-WinEvent -LogName System -MaxEvents 1)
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
        [pscustomobject]@{ 'Source' = $_.Name -replace '^Microsoft-Windows-', ''; 'Nombre' = $_.Count; 'C''est quoi ?' = (Expliquer-Source $_.Name); 'Dernier message' = ((($_.Group | Select-Object -First 1).Message -split "`n")[0]) }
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
    $dBad = @($disquesLus | Where-Object { $_.HealthStatus -in 'Warning', 'Unhealthy' })
    $dNV  = @($disquesLus | Where-Object { $_.HealthStatus -notin 'Healthy', 'Warning', 'Unhealthy' })
    $cLib   = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $freePct = if ($cLib.Size) { $cLib.FreeSpace / $cLib.Size * 100 } else { 0 }
    $checks = @(
        Ligne-Etat 'Windows activé' $(if (-not $lic) {'Info'} elseif ($lic.LicenseStatus -eq 1) {'OK'} else {'Warn'}) $(if (-not $lic) {'Impossible à vérifier'} elseif ($lic.LicenseStatus -eq 1) {'Oui'} else {'Non'})
        Ligne-Etat 'Antivirus' $(if (-not $avLu) {'NV'} elseif ($avActifs.Count) {'OK'} else {'Bad'}) $(if ($avActifs.Count) {$avNoms} elseif ($av.Count) {"$avNoms (désactivé)"} else {'Aucun détecté'})
        Ligne-Etat 'Pare-feu' $etatFw $(if ($autreFw.Count) {"$($autreFw[0].displayName)"} else {"$($fw.Count)/3 profils actifs"})
        Ligne-Etat 'Santé des disques' $(if ($dBad.Count) { if (@($dBad | Where-Object { $_.HealthStatus -eq 'Unhealthy' }).Count) {'Bad'} else {'Warn'} } elseif (-not $disquesLus.Count -or $dNV.Count) {'NV'} else {'OK'}) $(if ($dBad.Count) {"$($dBad.Count) disque(s) à surveiller"} else {'Bonne sur tous les disques'})
        Ligne-Etat 'Prédiction de panne (SMART)' $(if ($pannes.Count) {'Bad'} elseif ($predictions.Count) {'OK'} else {'Info'}) $(if ($pannes.Count) {"Panne annoncée par $($pannes -join ' ; '), sauvegarde tes fichiers"} elseif ($predictions.Count) {'Aucune panne annoncée'} else {'Non fournie par les disques de ce PC'})
        Ligne-Etat 'Mémoire RAM' $(if (-not $totalRam) {'NV'} elseif ($pctRam -ge 90) {'Warn'} else {'OK'}) ('{0:N0} % utilisée' -f $pctRam)
        Ligne-Etat 'Espace libre (Windows)' $(if (-not $cLib.Size) {'NV'} elseif ($freePct -le 5) {'Bad'} elseif ($freePct -le 10) {'Warn'} else {'OK'}) ('{0:N0} % libre sur {1}' -f $freePct, $env:SystemDrive)
        Ligne-Etat 'Pilotes' $(if (-not $pnp.Count) {'NV'} elseif (@($pbs).Count) {'Warn'} else {'OK'}) $(if (@($pbs).Count) {"$(@($pbs).Count) à installer ou à réparer"} else {'Aucun problème'})
        Ligne-Etat 'Plantages (30 jours)' $(if ($crashs.Count -ge 3) {'Warn'} elseif ($crashs.Count) {'Info'} elseif (-not $journalLu) {'NV'} else {'OK'}) "$($crashs.Count) relevé(s)"
        Ligne-Etat 'Mises à jour Windows' $(if (-not $derniereMaj) {'Info'} elseif ($derniereMaj.InstalledOn -ge (Get-Date).AddDays(-60)) {'OK'} else {'Warn'}) $(if ($derniereMaj) {'Dernière le ' + $derniereMaj.InstalledOn.ToString('dd/MM/yyyy')} else {'Date inconnue'})
        Ligne-Etat 'Wi-Fi / réseau' $(if ($internet) {'OK'} else {'Info'}) $(if ($internet) {'Connecté à internet'} elseif ($conf) {'Box trouvée, mais pas d''internet'} else {'Pas de connexion détectée'})
    )
    if ($bat) {
        $pBat = if ($design -and $plein) { [math]::Min(100, $plein / $design * 100) } else { $null }
        $checks += Ligne-Etat 'Batterie' $(if ($null -eq $pBat) {'Info'} elseif ($pBat -lt 60) {'Warn'} else {'OK'}) $(if ($null -eq $pBat) {'Usure non transmise par ce PC'} elseif ($pBat -lt 60) {'Usée, voir la page Batterie'} else {'État correct'})
    }
    TabB $P_Check 'Contrôles automatiques' (Avec-Explication $checks)

    # ---------------- Vue d'ensemble
    if ($astuces.Count) { TabB $P_Accueil '💡 Réglages à améliorer (rien de cassé)' $astuces }
    KVB $P_Accueil 'Ce PC' ([ordered]@{
        'Nom'           = $env:COMPUTERNAME
        'Marque / modèle' = "$($cs.Manufacturer) $($cs.Model)"
        'Type'          = $(if ($portable) { 'PC portable' } else { 'PC fixe' })
        'Windows'       = "$($os.Caption) - $activ"
        'Autre système' = $(if ($linux.Count) { "Linux, sur $(Taille ($linux | Measure-Object Taille -Sum).Sum) (double démarrage)" } else { 'Aucun trouvé' })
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

# Version testée du module, avec ses empreintes : ce code tourne en administrateur, un fichier modifié est refusé
$LHM = @{ Version = 'v0.9.6'; Zip = '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001'; Dll = '57dd4b669b9948b461eb6aecf3725c397aa22b7eac68b9e72ebd493076140525' }
function Empreinte-Dll($dossier) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $l = foreach ($f in [IO.Directory]::GetFiles($dossier, '*.dll') | Sort-Object { [IO.Path]::GetFileName($_).ToLowerInvariant() }) {
        "$([IO.Path]::GetFileName($f).ToLowerInvariant()):$([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($f))).Replace('-', '').ToLowerInvariant())"
    }
    [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($l -join "`n"))).Replace('-', '').ToLowerInvariant()
}
function Trouver-LibLHM {
    foreach ($f in Get-ChildItem $DossLHM -Recurse -Filter 'LibreHardwareMonitorLib.dll') { if ((Empreinte-Dll $f.DirectoryName) -eq $LHM.Dll) { return $f } }
}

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
$VentiloMini = 30   # jamais moins : si l'appli plante, le ventilateur tourne encore
$FichierVentilos = Join-Path $env:TEMP 'diagnostic-pc-ventilos.txt'
function Demarrage-PC { "$((Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyy-MM-dd HH:mm'))" }
function Restaurer-Ventilos {
    if (-not $script:ControlesManuels.Count) { return }
    foreach ($k in @($script:ControlesManuels.Keys)) {
        try { $script:ControlesManuels[$k].SetDefault() } catch { }
    }
    $script:ControlesManuels.Clear()
    $script:Secu = @{ Ratees = 0; Figees = 0; Avant = $null; GpuVu = $false }
    Remove-Item $FichierVentilos -Force
}
$script:Secu = @{ Ratees = 0; Figees = 0; Avant = $null; GpuVu = $false }
# Le marqueur reste seulement si l'appli a été coupée net pendant un réglage manuel, sans redémarrage du PC depuis
function Verifier-ArretBrutal {
    if (-not (Test-Path $FichierVentilos)) { return $false }
    $meme = [IO.File]::ReadAllText($FichierVentilos) -eq (Demarrage-PC)
    Remove-Item $FichierVentilos -Force
    $meme
}
function Regler-Ventilo($tag, [double]$valeur) {
    # Sans température du processeur, la sécurité ne peut pas fonctionner : pas de réglage manuel
    if ($null -eq (Temp-Cpu)) {
        $tag.Lbl.Text = T 'bloqué : température CPU non lue'; $tag.Lbl.Foreground = $C.orange
        return
    }
    $valeur = [math]::Max($VentiloMini, $valeur)
    try {
        if (-not $script:ControlesManuels.Count) { [IO.File]::WriteAllText($FichierVentilos, (Demarrage-PC)) }
        $script:ControlesManuels[$tag.Id] = $tag.Ctrl
        $tag.Ctrl.SetSoftware([float]$valeur)
        $tag.Lbl.Text = T ('{0:N0} % (manuel)' -f $valeur)
        $tag.Lbl.Foreground = $C.acc
    } catch {
        $script:ControlesManuels.Remove($tag.Id)
        $tag.Lbl.Text = T 'refusé par le matériel'
        $tag.Lbl.Foreground = $C.rouge
    }
}
# Sécurité : trop chaud, température perdue ou bloquée pendant un réglage manuel -> tout repasse en automatique
function Verif-Securite {
    if (-not $script:ControlesManuels.Count) { return }
    $tc = Temp-Cpu; $tg = Temp-Gpu; $tp = Temp-GpuPoint; $x = $script:Secu; $msg = $null
    if ($null -ne $tg) { $x.GpuVu = $true }
    if ($null -eq $tc -or ($x.GpuVu -and $null -eq $tg)) { $x.Ratees++ } else { $x.Ratees = 0 }
    # Un capteur qui donne pile la même valeur pendant 1 minute de vrai travail est sans doute bloqué
    if ($null -ne $tc -and $tc -eq $x.Avant -and (Charge-Cpu) -ge 50) { $x.Figees++ } else { $x.Figees = 0 }
    $x.Avant = $tc
    if (($null -ne $tc -and $tc -ge 90) -or ($null -ne $tg -and $tg -ge 88) -or ($null -ne $tp -and $tp -ge 110)) {
        $msg = "⛔ Sécurité : température trop haute ($(if ($null -ne $tc) { '{0:N0} °C CPU' -f $tc }) $(if ($null -ne $tg) { '{0:N0} °C GPU' -f $tg })). Tous les ventilateurs sont repassés en automatique."
    }
    elseif ($x.Ratees -ge 2) { $msg = '⛔ Sécurité : une température n''est plus lue. Tous les ventilateurs sont repassés en automatique.' }
    elseif ($x.Figees -ge 40) { $msg = '⛔ Sécurité : la température du processeur ne bouge plus, le capteur est peut-être bloqué. Tous les ventilateurs sont repassés en automatique.' }
    if (-not $msg) { return }
    Restaurer-Ventilos
    $script:MsgSecurite = $msg
    Statut $msg
    if ($Menu.SelectedItem -eq $P_Live) { Afficher-Page $P_Live }
}
# Une lecture, puis TOUJOURS la vérification, même si la lecture a échoué
function Lire-EtVerifier {
    try {
        if ($script:PC) { Lire-Capteurs -Update | Out-Null }
        if ($script:PollWmi) { Lire-FansWmi }
    } catch { Add-Content $FichierLog "$(Get-Date) Capteurs : $($_.Exception.Message)" }
    finally { Verif-Securite }
}
# Mise en veille ou arrêt de Windows : la carte mère reprend la main avant
function Surveiller-Veille {
    [Microsoft.Win32.SystemEvents]::add_PowerModeChanged({ param($s, $e) if ("$($e.Mode)" -eq 'Suspend') { Restaurer-Ventilos } })
    [Microsoft.Win32.SystemEvents]::add_SessionEnding({ param($s, $e) Restaurer-Ventilos })
}

function Relancer-Appli {
    $win.Close()   # d'abord fermer : les ventilateurs et les capteurs sont rendus avant que la nouvelle fenêtre s'en serve
    Start-Process 'powershell.exe' -ArgumentList "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
}
# ---------- Tout activer d'un coup (module + pilote)
function Activer-Capteurs {
    $ok = Demarrer-Fond 'try { @{ Pilote = (Installer-Composants) } } catch { @{ Erreur = $_.Exception.Message } }' { param($r) Finir-Activation $r }
    if (-not $ok) { Statut 'Un travail est déjà en cours, attends la fin.' }
}
function Finir-Activation($r) {
    if (-not $r -or $r.Erreur) {
        Statut 'Les capteurs n''ont pas pu être installés.'
        Informer "Impossible d'activer les capteurs : $($r.Erreur)`n`nVérifie la connexion internet (nécessaire la 1re fois)."
    }
    elseif ($r.Pilote -and $script:PC) { Relancer-Appli; return }   # le module était déjà chargé sans le pilote
    else {
        Init-Capteurs
        Statut $(if ($script:PC) { 'Capteurs chargés. Mise à jour toutes les 1,5 seconde.' } else { "Capteurs non chargés : $($script:ErreurLHM)" })
    }
    if ($Menu.SelectedItem) { Afficher-Page $Menu.SelectedItem }
}

function Init-Capteurs {
    Restaurer-Ventilos
    if (Verifier-ArretBrutal) { $script:MsgSecurite = '⚠ L''appli a été coupée pendant un réglage manuel des ventilateurs. Redémarre le PC pour les remettre en automatique.' }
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
            # Un composant qui ne répond plus garde ses vieilles valeurs : on ignore alors ses températures
            $lu = $true
            if ($Update) { try { $hw.Update() } catch { $lu = $false }; foreach ($sh in $hw.SubHardware) { try { $sh.Update() } catch { } } }
            foreach ($s in $hw.Sensors) { if ($lu -or [string]$s.SensorType -ne 'Temperature') { [void]$l.Add([pscustomobject]@{ Hw = $hw.Name; HwType = [string]$hw.HardwareType; S = $s }) } }
            foreach ($sh in $hw.SubHardware) {
                foreach ($s in $sh.Sensors) { [void]$l.Add([pscustomobject]@{ Hw = $sh.Name; HwType = [string]$sh.HardwareType; S = $s }) }
            }
        }
    }
    # Certains composants donnent aussi leurs limites (55 °C, 85 °C) : ce ne sont pas des températures
    $l = [System.Collections.ArrayList]@($l | Where-Object { [string]$_.S.SensorType -ne 'Temperature' -or $_.S.Name -notmatch 'Limit|Resolution|Warning|Critical' })
    $script:Capt = $l
    , $l
}

function Capteurs($type) {
    $l = @($script:Capt | Where-Object { [string]$_.S.SensorType -eq $type -and $null -ne $_.S.Value })
    if ($type -eq 'Fan' -and $script:FansWmi.Count) { $l += @($script:FansWmi.Values) }
    $l
}

function Plus-Haut($l) { $l = @($l | Where-Object { $_ }); if ($l.Count) { ($l | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum } else { $null } }
# Toujours le point le plus chaud. « Distance to TjMax » n'est pas une température, la moyenne cache un cœur brûlant,
# et « Tctl » seul est décalé de 10 à 27 °C sur certains Ryzen (quand « Tdie » existe, c'est lui le vrai).
function Temp-Cpu {
    $t = @(Capteurs 'Temperature' | Where-Object { $_.HwType -eq 'Cpu' -and $_.S.Name -notmatch 'Distance|Average' })
    if (@($t | Where-Object { $_.S.Name -match '\(Tdie\)' }).Count) { $t = @($t | Where-Object { $_.S.Name -notmatch '\(Tctl\)' }) }
    Plus-Haut $t
}
# Puce de la carte graphique la plus chaude (toutes les cartes du PC)
function Temp-Gpu {
    $t = @(Capteurs 'Temperature' | Where-Object { $_.HwType -like 'Gpu*' })
    $puce = @($t | Where-Object { $_.S.Name -match 'Core' })
    Plus-Haut $(if ($puce.Count) { $puce } else { $t })
}
# Point chaud et mémoire : normalement 10 à 25 °C au-dessus de la puce, donc une limite à part (110 °C)
function Temp-GpuPoint { Plus-Haut @(Capteurs 'Temperature' | Where-Object { $_.HwType -like 'Gpu*' -and $_.S.Name -match 'Hot Spot|Memory|Junction' }) }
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
    $tmp = Join-Path $env:TEMP "diagnostic-pc-$([guid]::NewGuid().ToString('N')).zip"
    try {
        Invoke-WebRequest "https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/$($LHM.Version)/LibreHardwareMonitor.zip" -OutFile $tmp -UseBasicParsing -ErrorAction Stop
        if ((Get-FileHash $tmp -Algorithm SHA256).Hash -ne $LHM.Zip) { throw 'Le module téléchargé n''est pas celui attendu. Rien n''a été installé.' }
        Statut 'Installation du module sur la clé…'
        Expand-Archive $tmp -DestinationPath (Join-Path $DossLHM $LHM.Version) -Force -ErrorAction Stop
    } finally { Remove-Item $tmp -Force }
    if (-not (Trouver-LibLHM)) { throw 'Le module capteurs n''a pas pu être vérifié après l''installation.' }
}
# Tourne en arrière-plan. Rend $true si le pilote vient d'être ajouté
function Installer-Composants {
    if (-not (Trouver-LibLHM)) { Installer-ModuleCapteurs }
    if (PawnIO-Installe) { return $false }
    Installer-PawnIO
    $true
}

# =====================================================================
#  INTERFACE (WPF)
# =====================================================================
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Diagnostic PC 10.3" Width="1250" Height="800" MinWidth="950" MinHeight="600"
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
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#3B82F6"/><Setter TargetName="Bd" Property="BorderThickness" Value="2"/></Trigger>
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
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#3B82F6"/><Setter TargetName="Bd" Property="BorderThickness" Value="2"/></Trigger>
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
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#3B82F6"/><Setter TargetName="Bd" Property="BorderThickness" Value="2"/></Trigger>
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
    if ($script:TxtTest) { $script:TxtTest.Text = T $t }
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
    foreach ($nomCol in $cols) { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $(if ($nomCol -in 'C''est quoi ?', 'Que faire ?') { '1.8*' } else { '*' }); $g.ColumnDefinitions.Add($cd) }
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
    foreach ($w in '2*', '230', '110', '200') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w; $g.ColumnDefinitions.Add($cd) }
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
        Lire-EtVerifier
        $nbH = Lire-FansHWiNFO
        if ($nbH -and -not $script:HWiNFOVu) { $script:HWiNFOVu = $true; if ($Menu.SelectedItem -eq $P_Live) { $script:Refresh = $true; Afficher-Page $P_Live; $script:Refresh = $false } }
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
            $y = $H - ([math]::Min(1.0, [double]$v / $s.Max)) * $H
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
    $exe = Get-ChildItem (Join-Path $Racine 'HWiNFO') -Recurse -Filter 'HWiNFO64.exe' | Select-Object -First 1
    if ($exe) {
        [void]$sp.Children.Add((Bouton '▶  Lancer HWiNFO (présent sur la clé)' { Start-Process (Get-ChildItem (Join-Path $Racine 'HWiNFO') -Recurse -Filter 'HWiNFO64.exe' | Select-Object -First 1).FullName }))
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
    [void]$sp.Children.Add((Bouton '🔎  Chercher les pilotes de mon modèle' { Ouvrir-Lien 'pilotes' } 'Prim'))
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
        try { Start-Process 'pnputil.exe' -ArgumentList '/scan-devices' -WindowStyle Hidden; Statut 'Windows réanalyse le matériel. Attends 10 secondes, puis relance l''analyse.' }
        catch { }
    }))
    [void]$sp.Children.Add((Bouton '⚙  Ouvrir le Gestionnaire de périphériques' { try { Start-Process 'devmgmt.msc' } catch { } }))
    [void]$sp.Children.Add((TB 'Pour un périphérique en erreur : dans le Gestionnaire de périphériques, clic droit dessus > « Mettre à jour le pilote » > « Rechercher automatiquement ». Si ça ne suffit pas : « Désinstaller le périphérique », puis redémarrer le PC, Windows le réinstalle tout seul.' 12.5 $C.doux))
}

# Un problème = une fiche : c'est quoi, que faire, et un bouton qui mène au bon endroit
function Modele-Pilotes {
    $pc = (@($script:Pages[$P_Mb] | Where-Object { $_.Titre -eq 'Ordinateur' })[0]).Data; $cm = (@($script:Pages[$P_Mb] | Where-Object { $_.Titre -eq 'Carte mère' })[0]).Data
    $x = if ($script:Portable) { "$($pc.Fabricant) $($pc.'Modèle')" } else { "$($cm.Fabricant) $($cm.'Modèle')" }
    ($x -replace '(?i)\b(COMPUTER INC\.?|Co\., Ltd\.?|Inc\.?|Corporation)', '' -replace '\s+', ' ').Trim()
}
function Ouvrir-Lien($quoi) {
    try {
        if ($quoi -eq 'pilotes') { Start-Process 'explorer.exe' "`"https://www.google.com/search?q=$([uri]::EscapeDataString("$(Modele-Pilotes) drivers support"))`"" }
        else { Start-Process $quoi }
    } catch { Statut 'Impossible d''ouvrir cette page sur ce PC.' }
}
function Fiche-Probleme($a) {
    $fiche = Fiche-Conseil $a.Msg
    $b = New-Object Windows.Controls.Border; $b.CornerRadius = 10; $b.Padding = '16,14'; $b.Margin = '0,0,0,10'; $b.Background = $(if ($a.Niveau -eq 'rouge') { $C.frouge } else { $C.forange })
    $pile = New-Object Windows.Controls.StackPanel
    [void]$pile.Children.Add((TB "$(if ($a.Niveau -eq 'rouge') { '⛔' } else { '⚠' })  $($a.Msg)" 15 $C.txt $true))
    foreach ($duo in @('C''est quoi ?', $fiche.Quoi), @('Que faire ?', $fiche.Texte)) {
        if (-not $duo[1]) { continue }
        $h = TB $duo[0] 12.5 $C.doux $true; $h.Margin = '0,10,0,2'; [void]$pile.Children.Add($h)
        [void]$pile.Children.Add((TB $duo[1] 13.5 $C.txt))
    }
    $ligne = New-Object Windows.Controls.WrapPanel
    if ($fiche.Bouton) { $x = Bouton $fiche.Bouton { Ouvrir-Lien $this.Tag } 'Prim'; $x.Tag = $fiche.Ouvre; [void]$ligne.Children.Add($x) }
    if ($fiche.Page) { $x = Bouton 'Voir le détail  →' { $Menu.SelectedItem = $this.Tag }; $x.Tag = (Get-Variable $fiche.Page -ValueOnly); [void]$ligne.Children.Add($x) }
    if ($ligne.Children.Count) { [void]$pile.Children.Add($ligne) }
    $b.Child = $pile; $b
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
        if ($mx -le 0 -and $tc -ge 65) { [void]$rows.Add((Ligne-Etat 'Ventilateur' 'Warn' 'Aucun ventilateur ne tourne alors que le PC chauffe')) }
        elseif ($mx -le 0) { [void]$rows.Add((Ligne-Etat 'Ventilateur' 'OK' 'À l''arrêt (le PC est froid)')) }
        else { [void]$rows.Add((Ligne-Etat 'Ventilateur' 'OK' ('{0:N0} tr/min (le plus rapide)' -f $mx))) }
    } else {
        [void]$rows.Add((Ligne-Etat 'Ventilateur' 'Info' 'Vitesse non transmise par ce PC (limite du constructeur)'))
    }
    [void]$rows.Add((Ligne-Etat 'Charge CPU' 'Info' ('{0:N0} %' -f (Charge-Cpu))))
    $sp = Carte '✅ En direct (se met à jour toutes les 6 secondes)'
    Rendu-Table $sp (Avec-Explication $rows)
}

# =====================================================================
#  TRAVAIL EN ARRIÈRE-PLAN : la fenêtre reste fluide pendant l'analyse et les tests
# =====================================================================
# Fonctions sans interface, copiées dans l'arrière-plan. « Statut » y est remplacé par une boîte aux lettres.
$FonctionsFond = 'Taille', 'OK', 'Warn', 'Bad', 'Pct', 'PctBon', 'Txt', 'KVB', 'TabB', 'TxtB', 'Alerte', 'Ligne-Etat', 'Grouper-Plantages',
    'Comparer-Mesures', 'Suivre-Evolution', 'Nommer-Disque', 'Antivirus-Actif', 'Decrire-Peripherique', 'Texte-Code', 'Solution-Pilote', 'Vitesse-Annoncee', 'Lire-Frequences', 'Autres-Systemes', 'Expliquer-Source', 'Expliquer-Controle', 'Avec-Explication', 'Scan-Tout', 'Empreinte-Dll', 'Trouver-LibLHM', 'PawnIO-Installe', 'Installer-PawnIO', 'Installer-ModuleCapteurs', 'Installer-Composants', 'Mesurer-Ping', 'Ligne-Ping', 'Mesurer-Connexion', 'Mesurer-Disque', 'Juger-Disque'
$script:Fond = $null
function Demarrer-Fond([string]$commande, [scriptblock]$fin) {
    if ($script:Fond) { return $false }
    $partage = [hashtable]::Synchronized(@{ Statut = '' })
    $vars = @{ NomsPages = $NomsPages; DossRap = $DossRap; FichierLog = $FichierLog; Partage = $partage; DossLHM = $DossLHM; LHM = $LHM }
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
    $script:Fond = @{ PS = $ps; RS = $rs; H = $ps.BeginInvoke(); Partage = $partage; Fin = $fin; Vu = ''; Debut = [DateTime]::UtcNow }
    $timerFond.Start()
    $true
}
function Suivre-Fond {
    $f = $script:Fond
    if (-not $f) { $timerFond.Stop(); return }
    $t = $f.Partage.Statut
    if ($t -and $t -ne $f.Vu) { $f.Vu = $t; $TxtStatut.Text = T $t; if ($script:TxtEtape) { $script:TxtEtape.Text = T $t } }
    if ($script:BtnPasser -and ([DateTime]::UtcNow - $f.Debut).TotalSeconds -gt 90) { $script:BtnPasser.Visibility = 'Visible' }
    if (-not $f.H.IsCompleted) { return }
    $timerFond.Stop(); $script:Fond = $null
    $res = $null
    try { $res = @($f.PS.EndInvoke($f.H))[-1] } catch { Add-Content $FichierLog "$(Get-Date) Fond : $($_.Exception | Out-String)" }
    $f.PS.Dispose(); $f.RS.Dispose()
    try { & $f.Fin $res } catch { Add-Content $FichierLog "$(Get-Date) Fond (fin) : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)" }
}
# Une étape bloquée (pilote ou disque qui ne répond plus) : on garde ce qui est déjà lu
function Passer-Analyse {
    $f = $script:Fond
    if (-not $f) { return }
    $timerFond.Stop(); $script:Fond = $null
    [void]$f.PS.BeginStop($null, $null)
    $p = $f.Partage; $pages = [ordered]@{}
    foreach ($nom in $NomsPages) { $pages[$nom] = New-Object System.Collections.ArrayList; if ($p.Pages.$nom) { $pages[$nom].AddRange(@($p.Pages.$nom)) } }
    $al = New-Object System.Collections.ArrayList; if ($p.Alertes) { $al.AddRange(@($p.Alertes)) }
    Finir-Analyse @{ Pages = $pages; Alertes = $al; Portable = [bool]$p.Portable; InfoPC = "$($p.InfoPC)"; IdPC = $p.IdPC }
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
    TabB $P_Outils $titre (@($rows) + (Ligne-Etat 'Test fait le' 'Info' (Get-Date -Format 'dd/MM/yyyy HH:mm')))
    Garder-Tests
}
# Les résultats restent sur la clé 7 jours, un fichier par PC : relancer l'analyse ou l'appli ne les efface plus
$AlertesTests = 'Refroidissement*', 'Carte graphique * chaude*', 'Disque lent*'
function Garder-Tests {
    if (-not $script:IdPC) { return }
    $al = @($script:Alertes | Where-Object { $msg = $_.Msg; @($AlertesTests | Where-Object { $msg -like $_ }).Count } | ForEach-Object { @{ Niveau = $_.Niveau; Msg = $_.Msg } })
    $blocs = @($script:Pages[$P_Outils] | ForEach-Object { @{ Titre = $_.Titre; Lignes = @($_.Data | ForEach-Object { @{ C = $_.'Contrôle'; R = $_.'Résultat' } }) } })
    try { [IO.File]::WriteAllText((Join-Path $DossRap "tests-$($script:IdPC).json"), (@{ Date = (Get-Date -Format 'yyyy-MM-dd'); Blocs = $blocs; Alertes = $al } | ConvertTo-Json -Depth 6)) } catch { }
}
function Reprendre-Tests {
    $f = Join-Path $DossRap "tests-$($script:IdPC).json"
    if (-not $script:IdPC -or $script:Pages[$P_Outils].Count -or -not (Test-Path $f)) { return }
    try {
        $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json
        if ([datetime]$j.Date -lt (Get-Date).Date.AddDays(-7)) { return }
        foreach ($b in $j.Blocs) { TabB $P_Outils $b.Titre @($b.Lignes | ForEach-Object { [pscustomobject]@{ 'Contrôle' = $_.C; 'Résultat' = $_.R } }) }
        foreach ($a in $j.Alertes) { Alerte $a.Niveau $a.Msg }
    } catch { Add-Content $FichierLog "$(Get-Date) Tests gardés : $($_.Exception.Message)" }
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
    $script:Stress = @{ Etat = $etat; Pool = $pool; Travaux = @($travaux); Fin = $fin; Duree = $secondes; Debut = (Temp-Cpu); Max = (Temp-Cpu); Trop = $false; Mesures = 0; Bouge = $false; Charges = @() }
}
function Arreter-Stress([switch]$Annule) {
    if (-not $script:Stress) { return }
    $st = $script:Stress; $script:Stress = $null
    $st.Etat.Stop = $true
    foreach ($j in $st.Travaux) { try { [void]$j.PS.EndInvoke($j.H) } catch { }; $j.PS.Dispose() }
    $st.Pool.Close(); $st.Pool.Dispose()
    if ($Annule -or $null -eq $st.Max) { return }
    # Charge lue mais trop faible, ou température qui n'a jamais bougé : le résultat ne vaudrait rien
    $charge = ($st.Charges | Measure-Object -Average).Average
    $nul = if ($st.Trop) { '' } elseif ($null -ne $charge -and $charge -lt 50) { 'Test non valable : le processeur n''a pas assez travaillé. Recommence.' }
        elseif ($st.Mesures -ge 10 -and -not $st.Bouge) { 'Test non valable : la température lue ne bouge pas, le capteur est peut-être bloqué.' }
    Bloc-Outils 'Résultat du test de refroidissement' @(
        Ligne-Etat 'Température au départ' 'Info' ('{0:N0} °C' -f $st.Debut)
        Ligne-Etat 'Température maximale' 'Info' ('{0:N0} °C' -f $st.Max)
        $(if ($nul) { Ligne-Etat 'Verdict' 'Warn' $nul } else { Juger-Refroidissement $st.Max $st.Trop })
    )
    Retirer-Alerte 'Refroidissement*'
    if ($nul) { return }
    if ($st.Trop) { Alerte 'rouge' ('Refroidissement insuffisant : {0:N0} °C en plein effort.' -f $st.Max) }
    elseif ($st.Max -ge 90) { Alerte 'orange' ('Refroidissement un peu juste : {0:N0} °C en plein effort.' -f $st.Max) }
    Garder-Tests
}
function Suivre-Stress {
    if (-not $script:Stress) { return }
    $st = $script:Stress
    Lire-Capteurs -Update | Out-Null
    $tc = Temp-Cpu
    if ($null -ne $tc -and $tc -gt $st.Max) { $st.Max = $tc }
    $st.Mesures++; if ($tc -ne $st.Debut) { $st.Bouge = $true }
    $ch = Charge-Cpu; if ($null -ne $ch -and $st.Mesures -gt 2) { $st.Charges += $ch }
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
    Garder-Tests
    Statut 'Test du disque terminé.'
}
function Retirer-Alerte($motif) { foreach ($vieux in @($script:Alertes | Where-Object { $_.Msg -like $motif })) { $script:Alertes.Remove($vieux) } }

# ---------- Carte graphique : une page du navigateur la fait travailler, l'appli surveille la température
$script:TestGpu = $null
$PageGpu = Join-Path $Racine 'outils\gpu.html'
function Charge-Gpu { $l = @(Capteurs 'Load' | Where-Object { $_.HwType -like 'Gpu*' -and $_.S.Name -match 'Core|3D' }); if ($l.Count) { ($l | ForEach-Object { [double]$_.S.Value } | Measure-Object -Maximum).Maximum } else { $null } }
function Ecrire-EtatGpu($temp, $reste, [bool]$fini) {
    $heure = [long]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalMilliseconds
    $j = @{ heure = $heure; temp = $temp; reste = $reste; fini = $fini; langue = $script:Langue } | ConvertTo-Json -Compress
    try { [IO.File]::WriteAllText((Join-Path $DossRap 'gpu-etat.js'), "recevoir($j);") } catch { }
}
function Demarrer-TestGpu([int]$secondes = 60) {
    $t0 = Temp-Gpu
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
    $tg = Temp-Gpu; $tp = Temp-GpuPoint; $ch = Charge-Gpu
    $la = [DateTime]::UtcNow; $pas = ($la - $g.Vu).TotalSeconds; $g.Vu = $la
    if ($null -ne $ch) { $g.ChargeLue = $true; if ($ch -ge 50) { $g.Effort += $pas }; if ($ch -gt $g.Charge) { $g.Charge = $ch } }
    if ($null -ne $tg -and $tg -gt $g.Max) { $g.Max = $tg }
    $reste = [math]::Max(0, ($g.Fin - [DateTime]::UtcNow).TotalSeconds)
    if ($null -eq $tg) { Arreter-TestGpu -Annule }
    elseif ($tg -ge 88) { Arreter-TestGpu -Trop $true }
    elseif ($null -ne $tp -and $tp -ge 110) { $g.Max = $tp; Arreter-TestGpu -Trop $true }
    elseif ($reste -le 0) { Arreter-TestGpu }
    if ($script:TestGpu) { Ecrire-EtatGpu $tg $reste $false; Statut ('Test de la carte graphique : {0:N0} °C, encore {1:N0} s' -f $tg, $reste) }
    else {
        Statut $(if ($null -eq $tg) { 'Test arrêté : la température n''est plus lue.' } else { 'Test de la carte graphique terminé.' })
        if ($Menu.SelectedItem -eq $P_Outils) { Afficher-Page $P_Outils }
    }
}
# Avancement d'un test, en grand sur la page
function Avancement($parent) { $script:TxtTest = TB $TxtStatut.Text 20 $C.txt $true; $script:TxtTest.Margin = '0,10,0,4'; [void]$parent.Children.Add($script:TxtTest) }
function Page-Outils {
    trap { Add-Content $FichierLog "$(Get-Date) Outils : $($_.InvocationInfo.PositionMessage) $($_.Exception.Message)"; continue }
    $sp = Carte '🌡 Test de refroidissement (1 minute)'
    [void]$sp.Children.Add((TB 'Fait travailler le processeur à fond et regarde s''il reste au frais. Le test s''arrête tout seul à 95 °C. Ferme d''abord tes jeux et tes logiciels.' 13.5 $C.doux))
    if ($script:Stress) { Avancement $sp; [void]$sp.Children.Add((Bouton '■  Arrêter le test' { Arreter-Stress -Annule; Statut 'Test arrêté.'; Afficher-Page $P_Outils })) }
    elseif ($null -eq (Temp-Cpu)) { [void]$sp.Children.Add((Bandeau 'orange' '⚠ La température du processeur n''est pas lue sur ce PC, donc le test est bloqué.' 'Active les capteurs dans la page « Ventilos & températures ».')) }
    elseif (-not $script:TestGpu) { [void]$sp.Children.Add((Bouton '▶  Lancer le test' { Restaurer-Ventilos; Demarrer-Stress 60; Afficher-Page $P_Outils } 'Prim')) }

    if (Test-Path $PageGpu) {
        $sp = Carte '🎮 Test de la carte graphique (1 minute)'
        [void]$sp.Children.Add((TB 'Ouvre une page dans ton navigateur qui fait travailler la carte graphique à fond. Garde cette page visible. Le test s''arrête tout seul à 88 °C.' 13.5 $C.doux))
        if ($script:TestGpu) { Avancement $sp; [void]$sp.Children.Add((Bouton '■  Arrêter le test' { Arreter-TestGpu -Annule; Statut 'Test arrêté.'; Afficher-Page $P_Outils })) }
        elseif ($null -eq (Temp-Gpu)) { [void]$sp.Children.Add((Bandeau 'orange' '⚠ La température de la carte graphique n''est pas lue sur ce PC, donc le test est bloqué.' 'Active les capteurs dans la page « Ventilos & températures ».')) }
        elseif (-not $script:Stress) {
            # explorer.exe ouvre la page sans les droits administrateur de l'appli
            [void]$sp.Children.Add((Bouton '▶  Lancer le test' { Restaurer-Ventilos; Demarrer-TestGpu 60; Start-Process 'explorer.exe' "`"$PageGpu`""; Afficher-Page $P_Outils } 'Prim'))
        }
    }

    $sp = Carte '💾 Test du disque de Windows (30 secondes)'
    [void]$sp.Children.Add((TB 'Mesure la vitesse du disque où Windows est installé avec un fichier temporaire de 512 Mo, effacé à la fin. Ferme d''abord les téléchargements et les jeux.' 13.5 $C.doux))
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
    foreach ($a in Alertes-Toutes) { $lignes += "- $($a.Msg)" }
    foreach ($b in @($script:Pages[$P_Accueil] | Where-Object { $_.Titre -like '💡*' })) { foreach ($x in $b.Data) { $lignes += "- $($x.'Réglage')" } }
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
    $script:LiveTuiles = @{}; $script:LiveCapt = @{}; $script:Canvas = $null; $script:TxtTest = $null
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
        foreach ($a in (Alertes-Toutes | Sort-Object { if ($_.Niveau -eq 'rouge') { 0 } else { 1 } })) {
            [void]$sp.Children.Add((Fiche-Probleme $a))
        }
    }
    if ($nom -eq $P_Live) { Page-Live }
    if ($nom -eq $P_Check) { Page-Checklist }
    # Les pilotes en erreur passent avant les boutons de réparation : on voit d'abord le problème
    $aReparer = $nom -eq $P_Peri -and @($script:Pages[$nom] | Where-Object { $_.Titre -eq 'Pilotes à installer ou à réparer' }).Count
    if ($nom -eq $P_Peri -and -not $aReparer) { Actions-Pilotes }
    if ($nom -eq $P_Outils) { Page-Outils }

    foreach ($b in $script:Pages[$nom]) {
        $sp = Carte $b.Titre
        switch ($b.Type) {
            'kv'    { Rendu-KV $sp $b.Data }
            'table' { Rendu-Table $sp $b.Data }
            'txt'   { [void]$sp.Children.Add((Valeur-UI $b.Data)) }
        }
        if ($aReparer -and $b.Titre -eq 'Pilotes à installer ou à réparer') { Actions-Pilotes }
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
            $this.IsEnabled = $false; Activer-Capteurs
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
    $script:Canvas.Width = 860; $script:Canvas.Height = 180; $script:Canvas.Background = $C.fond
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
                $this.IsEnabled = $false; Activer-Capteurs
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
    if ($script:MsgSecurite) { [void]$spc.Children.Add((Bandeau $(if ($script:MsgSecurite -like '⚠*') { 'orange' } else { 'rouge' }) $script:MsgSecurite)) }
    if ($pilotables.Count) {
        [void]$spc.Children.Add((TB 'Déplace un curseur pour imposer une vitesse. « Auto » rend la main au PC. Tout repasse en automatique quand tu fermes l''appli, quand le PC se met en veille, et tout seul si le processeur atteint 90 °C ou la carte graphique 88 °C. Le minimum est 30 %. Si l''appli plante, redémarre le PC.' 13 $C.doux))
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
            $sl.Minimum = [math]::Max($VentiloMini, [double]$ctl.MinSoftwareValue)
            [Windows.Automation.AutomationProperties]::SetName($sl, "$($x.S.Name)")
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
                if (-not $script:ControlesManuels.Count) { Remove-Item $FichierVentilos -Force }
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
$InfosPrivees = '^(N° (de )?série|MAC$|Adresse IP$|Passerelle|DNS$|Wi-Fi \(réseau\)|Identifiant$|Dernier message$|Commande$|Bluetooth$)'
# Rapport à partager : cache le nom du PC, de l'utilisateur, et le nom de tout dossier personnel
function Masquer-Noms([string]$s) {
    if (-not $script:Masquer) { return $s }
    $s = $s -replace '(?<=\\Users\\)[^\\/:*?"<>|\r\n]+', '[masqué]'
    foreach ($mot in $env:COMPUTERNAME, $env:USERNAME) {
        if ($mot -and $mot.Length -ge 3) { $s = $s -replace "(?<![\p{L}\d])$([regex]::Escape($mot))(?![\p{L}\d])", '[masqué]' }
    }
    $s
}
# Adresses IPv4, IPv6 et MAC, où qu'elles soient écrites (sauf dans un numéro de version, qui leur ressemble)
function Masquer-Adresses([string]$s) {
    $s = $s -replace '(?<![\w:])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![\w:])', '[masqué]'
    $s = $s -replace '(?<![\w:])(?:(?:[0-9a-f]{1,4}:){3,7}[0-9a-f]{0,4}|(?:(?:[0-9a-f]{1,4}:){1,7}|:):(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*)?)(?![\w:])', '[masqué]'
    $s -replace '(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])', '[masqué]'
}
function Valeur-Export($cle, $v, $ligne) {
    if (-not $script:Masquer -or (Txt $v) -eq '-') { return $v }
    if ($cle -match $InfosPrivees) { return '[masqué]' }
    if ($cle -eq 'Lecteur') { return "$v" -replace '^(\w:).*$', '$1' }   # sans le nom donné au disque
    if ($cle -eq 'Appareil USB' -and $ligne.'Catégorie' -in 'WPD', 'Bluetooth') { return '[masqué]' }   # souvent « Téléphone de … »
    if ($v -is [string] -and $cle -notmatch 'Version|pilote|Firmware') { return Masquer-Adresses $v }
    $v
}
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
    $toutes = @(Alertes-Toutes)
    $al = if ($toutes.Count) { ($toutes | ForEach-Object { "<div class=""alerte $($_.Niveau)"">$(E $_.Msg)$($fi = Fiche-Conseil $_.Msg; if ($fi) { "<br><small><b>$(E 'C''est quoi ?')</b> $(E $fi.Quoi)<br><b>$(E 'Que faire ?')</b> $(E $fi.Texte)</small>" })</div>" }) -join '' } else { "<div class=""alerte $((Verdict).Niveau)"">$(E (Verdict).Detail)</div>" }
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
                    foreach ($r in $rows) { [void]$h.Append('<tr>' + (($cols | ForEach-Object { "<td>$(Cell-Html (Valeur-Export $_ $r.$_ $r))</td>" }) -join '') + '</tr>') }
                    [void]$h.Append('</table></div>')
                }
            }
        }
        [void]$h.Append('</section>')
    }
    $css = 'body{margin:0;font-family:Segoe UI,Arial,sans-serif;background:#09090b;color:#fafafa}header{padding:26px 32px;background:#09090b;border-bottom:1px solid #27272a}header h1{margin:0}header p{margin:4px 0 0;color:#a1a1aa}main{max-width:1150px;margin:auto;padding:24px}section{background:#111113;border:1px solid #27272a;border-radius:12px;padding:16px 22px;margin-bottom:16px}h2{margin:0 0 8px}h3{color:#fafafa;font-size:14px;margin:16px 0 6px}table{width:100%;border-collapse:collapse;font-size:14px}th,td{text-align:left;padding:6px 10px;border-bottom:1px solid #27272a}th{color:#a1a1aa}.kv th{width:240px}.scroll{overflow-x:auto}.barre{position:relative;background:#27272a;border-radius:6px;height:18px;max-width:340px}.rempli{height:100%;border-radius:6px}.rempli.vert{background:#2f9e5f}.rempli.orange{background:#c98a1b}.rempli.rouge{background:#c23b3b}.barre span{position:absolute;inset:0;text-align:center;font-size:12px;line-height:18px}.tvert{color:#22c55e}.torange{color:#eab308}.trouge{color:#ef4444}.alerte{padding:9px 14px;border-radius:8px;margin-bottom:6px}.alerte.vert{background:#052e16}.alerte.orange{background:#422006}.alerte.rouge{background:#450a0a}.alerte.doux{background:#27272a}.vide{color:#a1a1aa}@media print{body,header,section{background:#fff!important;color:#000!important}.alerte{border:1px solid #999;background:#fff!important}}'
    $html = "<!DOCTYPE html><html lang=""$($script:Langue)""><head><meta charset=""utf-8""><title>$(E "Diagnostic $env:COMPUTERNAME")</title><style>$css</style></head><body><header><h1>🔍 $(E "Diagnostic de $env:COMPUTERNAME")</h1><p>$(E $script:InfoPC) · $(Get-Date -Format 'dd/MM/yyyy HH:mm')</p></header><main>$($h.ToString())</main></body></html>"
    $nomRapport = if ($Partage) { 'partage' } else { $env:COMPUTERNAME }
    $nomFichier = "Diagnostic_{0}_{1}.html" -f $nomRapport, (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
    # Clé pleine ou protégée en écriture : on essaie le Bureau, puis le dossier temporaire
    $f = $null; $erreurs = @()
    foreach ($dossier in $DossRap, [Environment]::GetFolderPath('Desktop'), $env:TEMP) {
        if (-not $dossier) { continue }
        $essai = [IO.Path]::Combine($dossier, $nomFichier)   # Join-Path échoue si la clé a été débranchée
        try { [System.IO.File]::WriteAllText($essai, $html, (New-Object System.Text.UTF8Encoding($true))); $f = $essai; break }
        catch { $erreurs += $_.Exception.Message; try { [IO.File]::Delete($essai) } catch { } }
    }
    if (-not $f) {
        Statut 'Le rapport n''a pas pu être enregistré.'
        Informer "Le rapport n'a pas pu être enregistré : $($erreurs[0])"
        return
    }
    # Le rapport de batterie de Windows contient le nom du PC : pas dans la version à partager
    if (-not $Partage -and (Get-CimInstance Win32_Battery)) {
        $fb = Join-Path (Split-Path $f) ("Batterie_{0}_{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HH-mm'))
        Start-Process 'powercfg.exe' -ArgumentList "/batteryreport /output `"$fb`"" -WindowStyle Hidden   # sans attendre : la fenêtre reste fluide
    }
    Statut "Rapport enregistré : $f"
    Start-Process $f
}

# =====================================================================
#  ÉVÉNEMENTS
# =====================================================================
function Lancer-Analyse {
    if ($script:Fond) { Statut 'Un travail est déjà en cours, attends la fin.'; return }
    # Pendant l'analyse, la sécurité des ventilateurs ne tourne pas : on les remet en automatique
    $timer.Stop(); Arreter-Stress -Annule; Arreter-TestGpu -Annule; Restaurer-Ventilos
    $Menu.Visibility = 'Hidden'; $BtnRescan.IsEnabled = $false; $BtnExport.IsEnabled = $false; $BtnCopier.IsEnabled = $false; $BtnRam.IsEnabled = $false
    $script:LiveTuiles = @{}; $script:LiveCapt = @{}; $script:Canvas = $null
    $Contenu.Children.Clear(); $TxtTitre.Text = T 'Analyse en cours…'
    $sp = Carte ''
    [void]$sp.Children.Add((TB 'Analyse complète du PC en cours, ça prend 20 à 40 secondes…' 15 $C.txt))
    $bar = Barre 0 $C.prim 420; $bar.IsIndeterminate = $true; $bar.HorizontalAlignment = 'Left'; $bar.Margin = '0,14,0,10'; [void]$sp.Children.Add($bar)
    $script:TxtEtape = TB 'Démarrage…' 13.5 $C.doux; [void]$sp.Children.Add($script:TxtEtape)
    $script:BtnPasser = Bouton 'Passer : une étape est bloquée' { Passer-Analyse }; $script:BtnPasser.Visibility = 'Collapsed'; [void]$sp.Children.Add($script:BtnPasser)
    [void](Demarrer-Fond '$null = Scan-Tout; @{ Pages = $script:Pages; Alertes = $script:Alertes; Portable = $script:Portable; InfoPC = $script:InfoPC; IdPC = $script:IdPC }' { param($res) Finir-Analyse $res })
}
function Finir-Analyse($res) {
    $script:TxtEtape = $null; $script:BtnPasser = $null
    if (-not $res) { $res = @{ Pages = @{}; Alertes = (New-Object System.Collections.ArrayList); Portable = $script:Portable; InfoPC = $script:InfoPC } }
    foreach ($nom in $NomsPages) { if ($null -eq $res.Pages.$nom) { $res.Pages[$nom] = New-Object System.Collections.ArrayList } }
    if ($res) {
        $script:Pages = $res.Pages; $script:Alertes = $res.Alertes
        $script:Portable = $res.Portable; $script:InfoPC = $res.InfoPC
        if ($res.IdPC) { $script:IdPC = $res.IdPC }
    }
    Reprendre-Tests
    # Ventilateurs lus par le BIOS (HP / Dell)
    $script:FansWmi = @{}; Lire-FansWmi; $script:PollWmi = $script:FansWmi.Count -gt 0
    $script:HWiNFOVu = (Lire-FansHWiNFO) -gt 0

    Statut 'Chargement des capteurs (ventilateurs, températures)…'
    if (-not $script:PC) { Init-Capteurs }
    $TxtPc.Text = "$env:COMPUTERNAME`n$script:InfoPC"
    $Menu.Items.Clear()
    foreach ($p in $NomsPages) { [void]$Menu.Items.Add($p) }
    $Menu.Visibility = 'Visible'; $BtnRescan.IsEnabled = $true; $BtnExport.IsEnabled = $true; $BtnCopier.IsEnabled = $true; $BtnRam.IsEnabled = $true
    $Menu.SelectedIndex = 0
    $nb = $script:Alertes.Count
    Statut "Analyse terminée · $nb problème(s) détecté(s) · capteurs : $(if ($script:PC) { 'en direct' } else { 'module non installé' })"
    if ($script:MsgSecurite -like '⚠*') { Statut $script:MsgSecurite }
    $timer.Start()
    # Proposer l'activation automatique des capteurs si quelque chose manque
    if (-not $script:DemandeFaite -and (-not $script:PC -or -not (PawnIO-Installe))) {
        $script:DemandeFaite = $true
        $r = Demander ("Pour afficher la vitesse des ventilateurs et les températures en direct, l'appli doit installer 2 composants gratuits :`n`n• le module capteurs (gardé sur la clé, une seule fois)`n• le pilote PawnIO (petit pilote signé, sur ce PC)`n`nInternet est nécessaire la première fois.`n`nInstaller maintenant ?") 'Diagnostic PC - Capteurs'
        if ($r -eq 'Yes') { Activer-Capteurs }
    }
}

$Menu.Add_SelectionChanged({ if ($Menu.SelectedItem) { Afficher-Page $Menu.SelectedItem } })
$timerCopie = New-Object System.Windows.Threading.DispatcherTimer; $timerCopie.Interval = [TimeSpan]::FromSeconds(3)
$timerCopie.Add_Tick({ $timerCopie.Stop(); $BtnCopier.Content = T '📋  Copier le résumé' })
$BtnCopier.Add_Click({
    try { [Windows.Clipboard]::SetText((Texte-Resume)); $BtnCopier.Content = T '✓  Résumé copié'; $timerCopie.Stop(); $timerCopie.Start(); Statut 'Résumé copié : colle-le où tu veux avec Ctrl + V. Il ne contient ni numéro de série ni nom du PC.' }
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
    if ($script:ControlesManuels.Count -and $Menu.SelectedItem -notin $P_Accueil, $P_Live) { Lire-EtVerifier }
})

# Filet de sécurité : une erreur dans l'interface ne doit jamais fermer l'appli
$win.Dispatcher.Add_UnhandledException({
    param($s, $e)
    Add-Content $FichierLog "$(Get-Date) Interface : $($e.Exception | Out-String)"
    $e.Handled = $true
})

$win.Add_ContentRendered({ Surveiller-Veille; Lancer-Analyse })
$win.Add_Closed({ $timer.Stop(); $timerFond.Stop(); Arreter-Stress -Annule; Arreter-TestGpu -Annule; Restaurer-Ventilos; if ($script:Fond) { [void]$script:Fond.PS.BeginStop($null, $null) }; if ($script:PC) { try { $script:PC.Close() } catch {} } })

try {
    [void]$win.ShowDialog()
} catch {
    Add-Content $FichierLog "$(Get-Date) Fatal : $($_ | Out-String)"
    [System.Windows.Forms.MessageBox]::Show((T "Erreur : $($_.Exception.Message)`nDétails dans Rapports\erreurs.log"), (T 'Diagnostic PC')) | Out-Null
}
