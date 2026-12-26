# Diagnostic PC

**Vérifie la santé d'un PC depuis une clé USB, sous Windows ou Linux.** Gratuit, en français, sans compte.

[![Tests](https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml/badge.svg)](https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml)
[![Licence MIT](https://img.shields.io/badge/licence-MIT-black)](LICENSE)

[Télécharger](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip) · [Nouveautés](CHANGELOG.md) · [Signaler un problème](https://github.com/NanaB007/diagnostic-pc/issues) · [English](#english)

![La checklist de la version Linux](images/checklist-linux.png)

*Version Linux, avec des données d'exemple.*

## À quoi ça sert

- **Trouver ce qui ne va pas** : une checklist avec ✔ bon, ⚠ à surveiller, ✖ problème.
- **Connaître le PC** : processeur, mémoire, carte graphique, disques, batterie, réseau.
- **Surveiller en direct** : températures, ventilateurs et charge, avec une courbe.
- **Garder une trace** : un rapport à ouvrir dans le navigateur, avec une version sans infos privées à partager.

## Lancer l'appli

### Windows 10 et 11

1. [Télécharge le fichier ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip) et **extrais-le** sur une clé USB ou dans un dossier.
2. Double-clique sur **`LANCER-DIAGNOSTIC.bat`**.
3. Réponds **Oui** quand Windows demande les droits administrateur.

### Linux (Ubuntu, Wubuntu, Mint, Debian)

1. Télécharge et extrais le même fichier ZIP.
2. Ouvre un terminal, écris `bash` puis un espace, et **glisse le fichier `linux/LANCER-DIAGNOSTIC.sh`** dedans.
3. Appuie sur Entrée, puis tape ton mot de passe. L'appli s'ouvre dans le navigateur.

Modes d'emploi complets : [Windows](LISEZ-MOI.txt) · [Linux](linux/LISEZ-MOI-LINUX.txt)

## Windows ou Linux : les différences

| | Windows | Linux |
|---|:---:|:---:|
| Analyse complète et checklist | ✔ | ✔ |
| Températures et ventilateurs en direct | ✔ (module à installer) | ✔ |
| Régler la vitesse des ventilateurs | ✔ (surtout PC fixes) | non |
| Aide pour les pilotes | ✔ Windows Update | ✔ ubuntu-drivers |
| Rapport à partager | ✔ | ✔ |

Beaucoup de PC portables ne transmettent pas la vitesse de leur ventilateur. L'appli te le dit quand c'est le cas.

## Sécurité et vie privée

- **Rien n'est envoyé sur internet** : l'analyse et les rapports restent sur ton PC ou ta clé.
- **Pourquoi les droits administrateur ?** Pour lire la santé des disques, les capteurs et l'état du système.
- **Windows** : pour les capteurs, l'appli propose de télécharger [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) et le pilote [PawnIO](https://pawnio.eu/), toujours avec ton accord.
- **Avant de partager un rapport**, choisis la version « à partager », puis relis-la. Le rapport complet contient des infos privées, comme les numéros de série.

## Aider le projet

Un bug, une idée, un PC mal reconnu ? [Ouvre une issue](https://github.com/NanaB007/diagnostic-pc/issues) avec le modèle du PC et un rapport « à partager ». Les corrections de code sont aussi les bienvenues.

Lancer les tests : `python3 -m unittest discover -s tests` sous Linux, `powershell -STA -ExecutionPolicy Bypass -File tests\test_windows.ps1` sous Windows.

## English

**Check a PC's health from a USB stick, on Windows or Linux.** Free and open source; the interface is in French.

- Hardware details, live temperatures and fan speeds, disk health, battery wear and a clear checklist.
- HTML report, with a version that hides serial numbers, network addresses and the PC name.
- Nothing is sent online.

**Windows 10/11:** [download the ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip), extract it and run `LANCER-DIAGNOSTIC.bat`.
**Linux:** run `bash linux/LANCER-DIAGNOSTIC.sh`.

Bug reports, translations and pull requests are welcome.

## Licence

[MIT](LICENSE) © 2026 NanaB007. Tu peux utiliser, modifier et partager ce projet en gardant cette mention.
