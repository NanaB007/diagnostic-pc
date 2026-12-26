#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Diagnostic PC - version Linux (Ubuntu, Wubuntu, Mint, Debian...)
Petit serveur local (127.0.0.1 uniquement) + interface dans le navigateur.
Aucune dependance : seulement Python 3 et les outils deja presents sur le systeme.
Lance-le avec LANCER-DIAGNOSTIC.sh (droits administrateur = plus d'informations).
"""
import glob
import hashlib
import json
import mmap
import os
import re
import secrets
import signal
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import html as H
from datetime import datetime
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

VERSION = "3.3"
BASE = os.path.dirname(os.path.abspath(__file__))
RAPPORTS = os.path.join(BASE, "Rapports")
RACINE = os.path.dirname(BASE)
IS_ROOT = hasattr(os, "geteuid") and os.geteuid() == 0
TOKEN = secrets.token_urlsafe(24)
PORT = 0

# --------------------------------------------------------------------------
# Outils de base
# --------------------------------------------------------------------------
ENV_C = dict(os.environ, LC_ALL="C", LANG="C")


def run(cmd, timeout=15):
    """Lance une commande et renvoie sa sortie (vide en cas d'echec)."""
    if not shutil.which(cmd[0]):
        return ""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout,
                           env=ENV_C, errors="replace")
        return r.stdout or ""
    except Exception:
        return ""


def have(x):
    return shutil.which(x) is not None


def rd(path, default=""):
    try:
        with open(path, "r", errors="replace") as f:
            return f.read().strip()
    except Exception:
        return default


def to_int(s, default=None):
    try:
        return int(str(s).strip())
    except Exception:
        return default


MASQUE = "[masqué]"
_MAC = re.compile(r"(?<![\w:])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![\w:])")
_IP6 = re.compile(r"(?<![\w:])(?:(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{0,4}"
                  r"|(?:(?:[0-9A-Fa-f]{1,4}:){1,7}|:):(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?)(?![\w:])")
_OCTET = r"(?:25[0-5]|2[0-4]\d|1?\d?\d)"
_IP4 = re.compile(r"(?<![\d.])(?:%s\.){3}%s(?![\d.])" % (_OCTET, _OCTET))


def masquer_prive(texte, secrets_connus):
    """Remplace dans un texte ce qui identifie le PC ou la personne : noms, adresses, dossiers, disques branchés."""
    texte = re.sub(r"(?<=/home/)[^/\s]+", MASQUE, texte)
    texte = re.sub(r"^(/(?:run/)?media/).+$", r"\1" + MASQUE, texte)      # /media/<utilisateur>/<nom du disque>
    texte = re.sub(r"^(?://|[\w.-]+:/).+$", MASQUE, texte)               # dossier partagé sur le réseau
    texte = re.sub(r"\b(enx|wlx)[0-9a-f]{12}\b", r"\1" + MASQUE, texte)  # nom de carte qui contient l'adresse MAC
    for mot in secrets_connus:
        if mot and len(mot) >= 3:
            texte = re.sub(r"(?<![A-Za-z0-9])%s(?![A-Za-z0-9])" % re.escape(mot), MASQUE, texte)
    for motif in (_MAC, _IP6, _IP4):
        texte = motif.sub(MASQUE, texte)
    return texte


def taille(octets):
    if octets is None:
        return "-"
    o = float(octets)
    for u in ["o", "Ko", "Mo", "Go", "To"]:
        if o < 1024 or u == "To":
            txt = ("%.0f" % o) if u in ("o", "Ko") else ("%.1f" % o)
            return txt.replace(".", ",") + " " + u
        o /= 1024.0


def log_erreur(ou):
    try:
        os.makedirs(RAPPORTS, exist_ok=True)
        with open(os.path.join(RAPPORTS, "erreurs-linux.log"), "a", encoding="utf-8") as f:
            f.write("[%s] %s\n%s\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), ou,
                                       traceback.format_exc()))
        rendre_a_l_utilisateur(os.path.join(RAPPORTS, "erreurs-linux.log"))
    except Exception:
        pass


# --------------------------------------------------------------------------
# Langue : le français est la langue du code, langues/en.json traduit à l'affichage
# --------------------------------------------------------------------------
F_LANGUE = os.path.join(RACINE, "langues", "en.json")
UNITES = (("To", "TB"), ("Go", "GB"), ("Mo", "MB"), ("Ko", "KB"))


class Traducteur:
    """Phrases fixes, puis motifs (phrases avec un nombre ou un nom). Même règle que T() sous Windows et en JavaScript."""

    def __init__(self, langue):
        self.textes, self.motifs, self.memo = {}, [], {}
        if langue == "en":
            try:
                with open(F_LANGUE, encoding="utf-8") as f:
                    j = json.load(f)
                self.textes = dict(map(tuple, j["textes"]))
                self.motifs = [(re.compile(a), b) for a, b in j["motifs"]]
            except (OSError, ValueError):
                pass   # fichier absent : l'appli reste en français

    def __call__(self, s):
        s = str(s)
        if not self.textes or not s:
            return s
        if s not in self.memo:
            self.memo[s] = self._traduire(s)
        return self.memo[s]

    def _traduire(self, s):
        res = self.textes.get(s)
        if res is None:
            m = re.match(r"^([^\w«(\[]+)([\s\S]+)$", s)
            if m:   # symbole ou émoji devant
                return m.group(1) + self(m.group(2))
            res = s
            for motif, modele in self.motifs:
                m = motif.search(s)
                if m:
                    res = re.sub(r"\{(\d)\}", lambda n: self(m.group(int(n.group(1))) or ""), modele)
                    break
        for fr, en in UNITES:
            res = re.sub(r"(?<=\d) %s\b" % fr, " " + en, res)
        res = re.sub(r"(?<=\d) tr/min", " rpm", res)
        return re.sub(r"(?<=\d),(?=\d+(?:$| ?(?:TB|GB|MB|KB|GHz|MHz|ms|°C|%|Wh?\b|mAh|V\b)))", ".", res)


def rendre_a_l_utilisateur(chemin):
    """Un fichier créé en administrateur doit rester lisible et supprimable par l'utilisateur."""
    try:
        os.chmod(chemin, 0o644)
        if IS_ROOT and os.environ.get("SUDO_UID"):
            os.chown(chemin, int(os.environ["SUDO_UID"]), int(os.environ.get("SUDO_GID", "-1")))
    except Exception:
        pass


def section(sid, titre):
    return {"id": sid, "titre": titre, "kv": [], "tables": [], "notes": []}


CHASSIS = {}
for _n in (3, 4, 5, 6, 7, 15, 16, 24):
    CHASSIS[_n] = "Ordinateur fixe"
for _n in (8, 9, 10, 11, 14, 30, 31, 32):
    CHASSIS[_n] = "Ordinateur portable"
CHASSIS[13] = "Tout-en-un"
CHASSIS[35] = CHASSIS[36] = "Mini PC"

# Donnees brutes pour la checklist
RAW = {}

# --------------------------------------------------------------------------
# Analyse complete
# --------------------------------------------------------------------------


def s_systeme():
    s = section("systeme", "Système")
    osr = {}
    for line in rd("/etc/os-release").splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            osr[k] = v.strip().strip('"')
    up = to_int(rd("/proc/uptime").split(".")[0], 0) or 0
    s["kv"] += [
        ["Système", osr.get("PRETTY_NAME", "Linux")],
        ["Basé sur", osr.get("ID_LIKE", osr.get("ID", "-"))],
        ["Noyau Linux", os.uname().release],
        ["Architecture", os.uname().machine],
        ["Nom du PC", socket.gethostname()],
        ["Bureau", os.environ.get("DIAG_BUREAU") or os.environ.get("XDG_CURRENT_DESKTOP") or "-"],
        ["Allumé depuis", "%d h %02d min" % (up // 3600, (up % 3600) // 60)],
        ["Démarrage", "UEFI" if os.path.isdir("/sys/firmware/efi") else "BIOS classique (Legacy)"],
        ["Droits administrateur", "Oui" if IS_ROOT else "Non (certaines infos manquent)"],
    ]
    return s


def s_machine():
    s = section("machine", "Marque et carte mère")
    d = "/sys/class/dmi/id/"
    ch = to_int(rd(d + "chassis_type"))
    RAW["portable"] = CHASSIS.get(ch) == "Ordinateur portable"
    s["kv"] += [
        ["Fabricant", rd(d + "sys_vendor") or "-"],
        ["Modèle", rd(d + "product_name") or "-"],
        ["Version", rd(d + "product_version") or "-"],
        ["Type", CHASSIS.get(ch, "Inconnu (%s)" % ch if ch else "Inconnu")],
        ["Carte mère", ("%s %s" % (rd(d + "board_vendor"), rd(d + "board_name"))).strip() or "-"],
        ["BIOS", ("%s %s" % (rd(d + "bios_vendor"), rd(d + "bios_version"))).strip() or "-"],
        ["Date du BIOS", rd(d + "bios_date") or "-"],
    ]
    return s


def s_cpu():
    s = section("cpu", "Processeur")
    info = {}
    for line in run(["lscpu"]).splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            info[k.strip()] = v.strip()
    modele = info.get("Model name")
    if not modele:
        m = re.search(r"model name\s*:\s*(.+)", rd("/proc/cpuinfo"))
        modele = m.group(1) if m else "-"
    threads = os.cpu_count() or 0
    coeurs = None
    try:
        coeurs = to_int(info.get("Core(s) per socket")) * to_int(info.get("Socket(s)", "1"))
    except Exception:
        pass
    fmax = info.get("CPU max MHz")
    gov = rd("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")
    s["kv"] += [
        ["Modèle", modele],
        ["Fabricant", info.get("Vendor ID", "-").replace("GenuineIntel", "Intel").replace("AuthenticAMD", "AMD")],
        ["Cœurs", str(coeurs) if coeurs else "-"],
        ["Threads", str(threads)],
        ["Fréquence max", ("%d MHz" % float(fmax)) if fmax else "-"],
        ["Cache L2 / L3", "%s / %s" % (info.get("L2 cache", "-"), info.get("L3 cache", "-"))],
        ["Virtualisation", info.get("Virtualization", "Non signalée")],
        ["Mode d'énergie", gov or "-"],
    ]
    return s


def astuce(reglage, quoi, faire):
    """Un réglage qui peut aller mieux. Ce n'est pas un problème : le bilan n'en tient pas compte."""
    RAW.setdefault("astuces", []).append({"reglage": reglage, "quoi": quoi, "faire": faire})


_VITESSES = {"DDR5": (5200, 5600, 6000, 6200, 6400, 6600, 6800, 7000, 7200, 7600, 7800, 8000, 8200, 8400),
             "DDR4": (2666, 2933, 3000, 3200, 3333, 3466, 3600, 3733, 3800, 4000, 4133, 4266, 4400)}


def vitesse_annoncee(genre, ref):
    """Vitesse écrite dans la référence d'une barrette (6400 Series, F5-6000J…, KF560C36)."""
    m = re.match(r"KF[45](\d\d)[CS]", ref)
    if m:
        return int(m.group(1)) * 100
    for v in re.findall(r"(?<!\d)\d{4}(?!\d)", ref):
        if int(v) in _VITESSES.get(genre, ()):
            return int(v)
    return None


def s_ram():
    s = section("ram", "Mémoire (RAM)")
    mi = {}
    for line in rd("/proc/meminfo").splitlines():
        p = line.split()
        if len(p) >= 2:
            mi[p[0].rstrip(":")] = to_int(p[1], 0) * 1024
    s["kv"] += [
        ["RAM totale", taille(mi.get("MemTotal"))],
        ["RAM disponible", taille(mi.get("MemAvailable"))],
        ["Mémoire d'échange (swap)", taille(mi.get("SwapTotal"))],
    ]
    out = run(["dmidecode", "-t", "17"]) if IS_ROOT else ""
    rows, vides = [], 0
    for b in out.split("\n\n"):
        if "Memory Device" not in b:
            continue
        d = {}
        for line in b.splitlines():
            if ":" in line:
                k, v = line.strip().split(":", 1)
                d[k.strip()] = v.strip()
        if not d.get("Size") or d["Size"].startswith("No Module"):
            vides += 1
            continue
        vit = d.get("Configured Memory Speed") or d.get("Speed") or "-"
        rows.append([d.get("Locator", "-"), d["Size"], d.get("Type", "-"), vit,
                     d.get("Manufacturer", "-"), d.get("Part Number", "-").strip()])
    if rows and not RAW.get("portable"):
        prevues = [vitesse_annoncee(r[2], r[5]) for r in rows]
        reelles = [to_int(r[3].split()[0]) for r in rows]
        if all(prevues) and all(reelles) and min(prevues) >= max(reelles) + 200:
            astuce("RAM à %d MT/s au lieu de %d" % (max(reelles), min(prevues)),
                   "D'après sa référence, ta RAM peut aller plus vite. Certains jeux y gagnent un peu de fluidité.",
                   "Dans le BIOS, active EXPO (AMD) ou XMP (Intel). Si le PC devient instable, remets comme avant.")
    if rows:
        s["tables"].append({"titre": "Barrettes installées",
                            "cols": ["Emplacement", "Taille", "Type", "Vitesse", "Marque", "Référence"],
                            "rows": rows})
        s["kv"].append(["Emplacements libres", str(vides)])
    elif not IS_ROOT:
        s["notes"].append("Lance l'appli avec le mot de passe administrateur pour voir les barrettes (marque, vitesse).")
    return s


def lire_edid(octets):
    """(nom de l'écran, fréquence maximale) d'après sa fiche d'identité."""
    nom, hz = "", None
    for i in (54, 72, 90, 108):
        b = octets[i:i + 18]
        if len(b) < 18 or b[:3] != b"\0\0\0":
            continue
        if b[3] == 0xFC:
            nom = b[5:18].split(b"\n")[0].decode("ascii", "replace").strip()
        elif b[3] == 0xFD:
            hz = b[6] + (255 if b[4] & 2 else 0)
    return nom, hz


def s_gpu():
    s = section("gpu", "Carte graphique et écrans")
    rows = []
    for dev in pci_devices():
        if any(x in dev["classe"] for x in ("VGA", "3D controller", "Display controller")):
            rows.append([dev["nom"], dev["pilote"] or "AUCUN"])
    if rows:
        s["tables"].append({"titre": "Cartes graphiques", "cols": ["Modèle", "Pilote utilisé"], "rows": rows})
    nv = run(["nvidia-smi", "--query-gpu=name,driver_version,memory.total", "--format=csv,noheader"])
    if nv.strip():
        s["kv"].append(["NVIDIA (nvidia-smi)", nv.strip()])
    ecr = []
    for c in sorted(glob.glob("/sys/class/drm/card*-*")):
        if rd(c + "/status") == "connected":
            modes = rd(c + "/modes").splitlines()
            try:
                with open(c + "/edid", "rb") as f:
                    nom, hz = lire_edid(f.read(128))
            except OSError:
                nom, hz = "", None
            ecr.append([os.path.basename(c).split("-", 1)[1], nom or "-", modes[0] if modes else "-", "%d Hz" % hz if hz else "-"])
    if ecr:
        s["tables"].append({"titre": "Écrans branchés", "cols": ["Sortie", "Modèle", "Résolution max", "Fréquence max"], "rows": ecr})
        s["notes"].append("Si ton écran peut monter haut en Hz, vérifie que tu en profites : Paramètres > Écrans > Fréquence.")
    return s


_PCI = None


def pci_devices():
    global _PCI
    if _PCI is not None:
        return _PCI
    devs, cur = [], None
    for line in run(["lspci", "-k"]).splitlines():
        if line and not line[0].isspace():
            m = re.match(r"(\S+)\s+([^:]+):\s*(.*)", line)
            if m:
                cur = {"slot": m.group(1), "classe": m.group(2), "nom": m.group(3), "pilote": "", "modules": ""}
                devs.append(cur)
        elif cur is not None:
            t = line.strip()
            if t.startswith("Kernel driver in use:"):
                cur["pilote"] = t.split(":", 1)[1].strip()
            elif t.startswith("Kernel modules:"):
                cur["modules"] = t.split(":", 1)[1].strip()
    _PCI = devs
    return devs


def alertes_smart(sm):
    """Signes d'usure que le verdict SMART global ne montre pas toujours."""
    res = []
    noms = {5: "secteurs réalloués", 197: "secteurs instables", 198: "secteurs illisibles"}
    for a in (sm.get("ata_smart_attributes") or {}).get("table", []):
        v = (a.get("raw") or {}).get("value") or 0
        if a.get("id") in noms and v > 0:
            res.append("%d %s" % (v, noms[a["id"]]))
    nv = sm.get("nvme_smart_health_information_log") or {}
    if (nv.get("percentage_used") or 0) >= 90:
        res.append("SSD usé à %d %%" % nv["percentage_used"])
    if (nv.get("media_errors") or 0) > 0:
        res.append("%d erreurs de lecture" % nv["media_errors"])
    return res


def autres_systemes(sortie):
    """Partitions de Windows (NTFS ou BitLocker) d'au moins 20 Go : [(nom, taille)]."""
    trouve = []

    def voir(liste):
        for d in liste or []:
            if str(d.get("fstype") or "").lower() in ("ntfs", "bitlocker") and (to_int(d.get("size"), 0) or 0) >= 20 * 1024 ** 3:
                trouve.append((d.get("name"), to_int(d.get("size"))))
            voir(d.get("children"))
    try:
        voir(json.loads(sortie or "{}").get("blockdevices"))
    except ValueError:
        pass
    return trouve


def s_stockage():
    s = section("stockage", "Stockage (disques)")
    RAW["smart"] = []
    RAW["smart_alertes"] = []
    RAW["smart_non_lus"] = []
    RAW["usure"] = {}
    try:
        data = json.loads(run(["lsblk", "-J", "-b", "-d", "-o", "NAME,MODEL,SIZE,ROTA,TRAN,TYPE,RM"]) or "{}")
    except Exception:
        data = {}
    rows = []
    for d in data.get("blockdevices", []):
        if d.get("type") != "disk" or str(d.get("name", "")).startswith(("loop", "zram", "ram")):
            continue
        nom = d.get("name")
        rota = str(d.get("rota")) in ("1", "True", "true")
        tran = (d.get("tran") or "").upper()
        genre = "NVMe" if nom.startswith("nvme") else ("Disque dur (HDD)" if rota else "SSD")
        if str(d.get("rm")) in ("1", "True", "true") or tran == "USB":
            genre += " - USB/amovible"
        etat, temp, heures, usure = "-", "-", "-", "-"
        alertes = []
        if IS_ROOT and have("smartctl"):
            try:
                sm = json.loads(run(["smartctl", "-H", "-A", "-i", "-j", "/dev/" + nom], timeout=20) or "{}")
                st = sm.get("smart_status", {})
                if "passed" in st:
                    etat = "OK" if st["passed"] else "PROBLÈME"
                    RAW["smart"].append((nom, st["passed"]))
                if sm.get("temperature", {}).get("current") is not None:
                    temp = "%s °C" % sm["temperature"]["current"]
                if sm.get("power_on_time", {}).get("hours") is not None:
                    heures = "%s h" % sm["power_on_time"]["hours"]
                nv = sm.get("nvme_smart_health_information_log", {})
                if "percentage_used" in nv:
                    usure = "%s %%" % nv["percentage_used"]
                    RAW["usure"][nom] = nv["percentage_used"]
                alertes = alertes_smart(sm)
                if alertes:
                    RAW["smart_alertes"].append((nom, alertes))
                    if etat in ("OK", "-"):
                        etat = "À surveiller : " + ", ".join(alertes)
            except Exception:
                log_erreur("smartctl " + nom)
        # Une clé USB n'a en général pas de SMART : on ne le signale que pour les disques internes
        if etat == "-" and "amovible" not in genre:
            RAW["smart_non_lus"].append(nom)
        rows.append([nom, (d.get("model") or "-").strip(), taille(d.get("size")), genre, etat, temp, heures, usure])
    s["tables"].append({"titre": "Disques", "cols": ["Nom", "Modèle", "Taille", "Type", "Santé SMART",
                                                     "Température", "Heures d'utilisation", "Usure"], "rows": rows})
    if not IS_ROOT:
        s["notes"].append("La santé des disques (SMART) demande le mot de passe administrateur.")
    elif not have("smartctl"):
        s["notes"].append("Pour la santé des disques, installe smartmontools : sudo apt install smartmontools")
    autres = autres_systemes(run(["lsblk", "-J", "-b", "-o", "NAME,FSTYPE,SIZE"]))
    if autres:
        s["tables"].append({"titre": "Place utilisée par Windows", "cols": ["Partition", "Taille", "C'est quoi ?"], "rows": [
            [n, taille(t), "Windows ou ses fichiers (double démarrage). C'est normal : ne formate pas cette place."] for n, t in autres]})
    parts = []
    RAW["racine_libre"] = None
    RAW["pleines"] = []
    for line in run(["df", "-B1", "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs", "-x", "overlay",
                     "--output=source,fstype,size,used,avail,target"]).splitlines()[1:]:
        p = line.split()
        if len(p) < 6 or not p[2].isdigit():
            continue
        tot, used, av = int(p[2]), int(p[3]), int(p[4])
        if tot == 0:
            continue
        # Comme « df » : l'espace réservé au système n'est pas disponible pour l'utilisateur
        pct = round(100 * used / (used + av)) if used + av else 100
        if p[5] == "/":
            RAW["racine_libre"] = 100 - pct
        # Les autres dossiers (/home…), sauf le démarrage, les disques branchés et les images en lecture seule
        elif pct >= 90 and p[1] not in ("iso9660", "udf", "squashfs") and not p[5].startswith(
                ("/boot", "/media", "/run", "/snap", "/efi", "/cdrom")):
            RAW["pleines"].append((" ".join(p[5:]), pct))
        parts.append([" ".join(p[5:]), p[0], p[1], taille(tot), taille(av), "%d %%" % pct])
    s["tables"].append({"titre": "Partitions", "cols": ["Dossier", "Partition", "Format", "Taille", "Libre",
                                                        "Rempli"], "rows": parts})
    return s


def s_reseau():
    s = section("reseau", "Réseau")
    try:
        addrs = json.loads(run(["ip", "-j", "addr", "show"]) or "[]")
    except Exception:
        addrs = []
    rows = []
    for a in addrs:
        n = a.get("ifname", "")
        if n == "lo":
            continue
        ip4 = ", ".join("%s/%s" % (i["local"], i["prefixlen"]) for i in a.get("addr_info", [])
                        if i.get("family") == "inet") or "-"
        drv = os.path.basename(os.path.realpath("/sys/class/net/%s/device/driver" % n)) \
            if os.path.exists("/sys/class/net/%s/device/driver" % n) else "-"
        genre = "Wi-Fi" if os.path.isdir("/sys/class/net/%s/wireless" % n) else \
            ("Ethernet" if os.path.exists("/sys/class/net/%s/device" % n) else "Virtuel")
        vit = rd("/sys/class/net/%s/speed" % n)
        vit = (vit + " Mb/s") if vit and vit.lstrip("-").isdigit() and int(vit) > 0 else "-"
        etat = {"UP": "Connecté", "DOWN": "Déconnecté"}.get(a.get("operstate"), a.get("operstate", "-"))
        rows.append([n, genre, etat, ip4, vit, drv])
    s["tables"].append({"titre": "Cartes réseau", "cols": ["Nom", "Type", "État", "Adresse IP", "Vitesse",
                                                           "Pilote"], "rows": rows})
    try:
        r = json.loads(run(["ip", "-j", "route", "show", "default"]) or "[]")
        if r:
            s["kv"].append(["Box / passerelle", r[0].get("gateway", "-")])
    except Exception:
        pass
    dns = re.findall(r"^nameserver\s+(\S+)", rd("/etc/resolv.conf"), re.M)
    if dns:
        s["kv"].append(["DNS", ", ".join(dns)])
    wifi = run(["nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL,CHAN", "dev", "wifi", "list", "--rescan", "no"])
    for line in wifi.splitlines():
        # nmcli écrit « \: » quand le nom du Wi-Fi contient deux-points
        p = [x.replace("\\:", ":") for x in re.split(r"(?<!\\):", line)]
        if p and p[0] == "yes" and len(p) >= 4:
            s["kv"] += [["Wi-Fi connecté", p[1] or "(caché)"], ["Signal Wi-Fi", p[2] + " %"], ["Canal", p[3]]]
    return s


def batteries():
    res = []
    for p in sorted(glob.glob("/sys/class/power_supply/*")):
        if rd(p + "/type") != "Battery":
            continue
        e = bool(rd(p + "/energy_full"))
        full = to_int(rd(p + ("/energy_full" if e else "/charge_full")))
        design = to_int(rd(p + ("/energy_full_design" if e else "/charge_full_design")))
        unite = "Wh" if e else "mAh"
        div = 1e6 if e else 1e3
        sante = min(100, round(100.0 * full / design)) if full and design else None
        res.append({
            "nom": os.path.basename(p),
            "fabricant": rd(p + "/manufacturer") or "-",
            "modele": rd(p + "/model_name") or "-",
            "techno": rd(p + "/technology") or "-",
            "etat": rd(p + "/status") or "-",
            "charge": to_int(rd(p + "/capacity")),
            "full": ("%.1f %s" % (full / div, unite)).replace(".", ",") if full else "-",
            "design": ("%.1f %s" % (design / div, unite)).replace(".", ",") if design else "-",
            "sante": sante,
            "cycles": rd(p + "/cycle_count") or "-",
        })
    return res


ETATS_BAT = {"Charging": "En charge", "Discharging": "Sur batterie", "Full": "Pleine",
             "Not charging": "Branché, ne charge pas", "Unknown": "Inconnu"}


def s_batterie():
    s = section("batterie", "Batterie")
    bs = batteries()
    RAW["batteries"] = bs
    if not bs:
        s["notes"].append("Aucune batterie détectée (PC fixe, ou batterie retirée).")
    for b in bs:
        s["kv"] += [
            ["Batterie", "%s %s" % (b["fabricant"], b["modele"])],
            ["Technologie", b["techno"]],
            ["État", ETATS_BAT.get(b["etat"], b["etat"])],
            ["Charge", "%s %%" % b["charge"] if b["charge"] is not None else "-"],
            ["Capacité d'origine", b["design"]],
            ["Capacité actuelle (pleine)", b["full"]],
            ["Santé", "%s %%" % b["sante"] if b["sante"] is not None else "-"],
            ["Cycles de charge", b["cycles"] if b["cycles"] not in ("0", "") else "Non transmis"],
        ]
    return s


def expliquer_appareil(classe):
    """(ce que c'est, quoi faire) pour un appareil sans pilote."""
    c = classe.lower()
    chercher = "Va dans la page « Réparer les pilotes »."
    if "network" in c or "wireless" in c:
        return "Carte Wi-Fi", "Branche un câble réseau, puis va dans la page « Réparer les pilotes »."
    if "ethernet" in c:
        return "Carte réseau", chercher
    if "audio" in c or "multimedia" in c:
        return "Son (audio)", chercher
    if "vga" in c or "3d" in c or "display" in c:
        return "Carte graphique", chercher
    if "encryption" in c or "communication" in c:
        return "Pièce de sécurité ou de gestion du PC", "Le plus souvent sans gravité : rien à faire."
    return "Pièce de la carte mère (chipset)", "Mets Linux à jour, puis redémarre le PC."


def s_peripheriques():
    s = section("peripheriques", "Périphériques et pilotes")
    rows, sans = [], []
    for d in pci_devices():
        rows.append([d["classe"], d["nom"], d["pilote"] or "AUCUN"])
        if not d["pilote"] and not any(x in d["classe"] for x in ("Host bridge", "ISA bridge", "PCI bridge",
                                                                  "Signal processing", "RAM memory", "Memory controller",
                                                                  "Non-Essential", "Performance counters",
                                                                  "SMBus", "System peripheral")):
            sans.append(list(expliquer_appareil(d["classe"])[:1]) + [d["nom"], d["modules"] or "-", expliquer_appareil(d["classe"])[1]])
    RAW["sans_pilote"] = sans if rows else None   # None : lspci absent, on ne sait pas
    if sans:
        s["tables"].append({"titre": "⚠ Appareils SANS pilote", "cols": ["C'est quoi ?", "Appareil", "Pilotes possibles", "Que faire ?"],
                            "rows": sans})
    s["tables"].append({"titre": "Appareils internes (PCI)", "cols": ["Type", "Appareil", "Pilote"], "rows": rows})
    usb = []
    for line in run(["lsusb"]).splitlines():
        m = re.match(r"Bus (\d+) Device (\d+): ID (\S+)\s*(.*)", line)
        if m and "root hub" not in m.group(4).lower():
            usb.append([m.group(1), m.group(3), m.group(4) or "-"])
    if usb:
        s["tables"].append({"titre": "Appareils USB", "cols": ["Bus", "ID", "Appareil"], "rows": usb})
    err = run(["journalctl", "-k", "-p", "3", "-b", "--no-pager", "-q", "-o", "short"], timeout=20).splitlines()
    # Sans droits, le journal peut paraître vide alors qu'il ne l'est pas
    RAW["erreurs_noyau"] = len(err) if (err or IS_ROOT) and have("journalctl") else None
    if err:
        s["tables"].append({"titre": "Erreurs du noyau depuis le démarrage (%d, les 15 dernières)" % len(err),
                            "cols": ["Message"], "rows": [[e] for e in err[-15:]]})
    return s


def s_securite():
    s = section("securite", "Sécurité et mises à jour")
    sb = "Non disponible (démarrage BIOS classique)"
    if os.path.isdir("/sys/firmware/efi"):
        sb = "Inconnu"
        f = glob.glob("/sys/firmware/efi/efivars/SecureBoot-*")
        if f:
            try:
                with open(f[0], "rb") as fh:
                    sb = "Activé" if fh.read()[-1] == 1 else "Désactivé"
            except Exception:
                pass
    tpm = "Absente"
    if os.path.exists("/sys/class/tpm/tpm0"):
        tpm = "Présente (version %s)" % (rd("/sys/class/tpm/tpm0/tpm_version_major") or "?")
    fw = "-"
    RAW["ufw"] = have("ufw")
    if IS_ROOT and have("ufw"):
        o = run(["ufw", "status"])
        fw = "Activé" if "Status: active" in o else ("Désactivé" if o else "-")
    RAW["parefeu"] = fw
    maj = None
    if have("apt"):
        o = run(["apt", "list", "--upgradable"], timeout=40)
        maj = sum(1 for line in o.splitlines() if "upgradable from" in line)
    RAW["maj"] = maj
    dates = [os.path.getmtime(f) for f in ("/var/lib/apt/periodic/update-success-stamp", "/var/lib/apt/lists")
             if os.path.exists(f)]
    RAW["maj_age"] = int((time.time() - max(dates)) / 86400) if dates else None
    failed = [line.split()[0] for line in run(["systemctl", "--failed", "--no-legend", "--plain"]).splitlines()
              if line.strip()]
    RAW["services_echec"] = failed if have("systemctl") else None
    s["kv"] += [
        ["Secure Boot", sb],
        ["Puce TPM", tpm],
        ["Pare-feu (ufw)", fw if IS_ROOT else "Demande les droits admin"],
        ["Mises à jour en attente", str(maj) if maj is not None else "-"],
        ["Services en échec", ", ".join(failed) if failed else ("Aucun" if have("systemctl") else "-")],
    ]
    return s


def s_logiciels():
    s = section("logiciels", "Logiciels")
    deb = run(["dpkg-query", "-f", ".\n", "-W"]).count("\n")
    snap = max(0, len(run(["snap", "list"]).splitlines()) - 1)
    flat = len(run(["flatpak", "list", "--app"]).splitlines())
    s["kv"] += [
        ["Paquets installés (apt)", str(deb) if deb else "-"],
        ["Applications Snap", str(snap) if have("snap") else "-"],
        ["Applications Flatpak", str(flat) if have("flatpak") else "-"],
        ["Python", sys.version.split()[0]],
        ["Version de l'appli", VERSION],
    ]
    return s


ANALYSES = [s_systeme, s_machine, s_cpu, s_ram, s_gpu, s_stockage, s_reseau, s_batterie,
            s_peripheriques, s_securite, s_logiciels]

ETAT_SCAN = {"pret": False, "etape": "", "sections": [], "date": "", "evolution": None}
VERROU = threading.Lock()


def demander_scan():
    """Lance une analyse, sauf si une autre est déjà en cours."""
    with VERROU:
        if not ETAT_SCAN["pret"]:
            return
        ETAT_SCAN.update({"pret": False, "sections": []})
    threading.Thread(target=lancer_scan, daemon=True).start()


def lancer_scan():
    global _PCI
    _PCI = None
    RAW["astuces"] = []
    res = []
    for f in ANALYSES:
        ETAT_SCAN["etape"] = f.__name__[2:]
        try:
            res.append(f())
        except Exception:
            log_erreur(f.__name__)
            sec = section(f.__name__[2:], f.__name__[2:].capitalize())
            sec["notes"].append("Cette partie n'a pas pu être lue (voir Rapports/erreurs-linux.log).")
            res.append(sec)
    try:
        evolution = suivre_evolution()
    except Exception:
        log_erreur("evolution")
        evolution = None
    with VERROU:
        ETAT_SCAN.update({"pret": True, "etape": "", "sections": res, "evolution": evolution,
                          "date": datetime.now().strftime("%d/%m/%Y %H:%M")})


# --------------------------------------------------------------------------
# Évolution : compare avec la dernière analyse faite un autre jour sur ce PC
# --------------------------------------------------------------------------


def comparer(avant, apres):
    lignes = []

    def ecart(nom, a, b, unite, mieux_haut, seuil=1):
        if nombre(a) is None or nombre(b) is None:
            return
        diff = round(b - a)
        bon = diff == 0 or (diff > 0) == mieux_haut
        lignes.append({"mesure": nom, "avant": "%d%s" % (round(a), unite), "maintenant": "%d%s" % (round(b), unite),
                       "ecart": "Stable" if diff == 0 else "%+d%s" % (diff, unite), "etat": "ok" if bon else "txt" if abs(diff) < seuil else "warn"})

    ecart("Santé de la batterie", avant.get("batterie"), apres.get("batterie"), " %", True)
    ecart("Espace libre (système)", avant.get("libre"), apres.get("libre"), " %", True, 3)
    for disque, val in (apres.get("usure") or {}).items():
        ecart("Usure du disque " + disque, (avant.get("usure") or {}).get(disque), val, " %", False)
    ecart("Appareils sans pilote", avant.get("sans_pilote"), apres.get("sans_pilote"), "", False)
    ecart("Services en échec", avant.get("services"), apres.get("services"), "", False)
    return lignes


def id_pc():
    return hashlib.sha256((rd("/etc/machine-id") or socket.gethostname()).encode()).hexdigest()[:12]


def suivre_evolution(jour=None):
    jour = jour or datetime.now().strftime("%Y-%m-%d")
    bat = RAW.get("batteries") or [{}]
    mesure = {"jour": jour, "batterie": bat[0].get("sante"), "libre": RAW.get("racine_libre"),
              "usure": RAW.get("usure") or {},
              "sans_pilote": len(RAW["sans_pilote"]) if RAW.get("sans_pilote") is not None else None,
              "services": len(RAW["services_echec"]) if RAW.get("services_echec") is not None else None}
    f = os.path.join(RAPPORTS, "historique-linux-%s.jsonl" % id_pc())
    passe = []
    for ligne in rd(f).splitlines():
        try:
            m = json.loads(ligne)
            if isinstance(m, dict) and m.get("jour") and m["jour"] != jour:
                passe.append(m)
        except ValueError:
            pass
    try:   # une mesure par jour, 100 jours gardés
        os.makedirs(RAPPORTS, exist_ok=True)
        with open(f, "w", encoding="utf-8") as fh:
            fh.write("".join(json.dumps(m, ensure_ascii=False) + "\n" for m in passe[-99:] + [mesure]))
        rendre_a_l_utilisateur(f)
    except OSError:
        pass   # clé en lecture seule
    if not passe:
        return {"depuis": None, "lignes": []}
    depuis = "/".join(reversed(str(passe[-1]["jour"]).split("-")))
    return {"depuis": depuis, "lignes": comparer(passe[-1], mesure)}


# --------------------------------------------------------------------------
# Capteurs en direct
# --------------------------------------------------------------------------
_PREV_STAT = None
_NV_CACHE = {"t": 0, "temp": []}


def cpu_usage():
    global _PREV_STAT
    p = rd("/proc/stat").splitlines()
    if not p:
        return None
    v = [int(x) for x in p[0].split()[1:9]]   # la suite (guest) est déjà comptée dans « user »
    idle, tot = v[3] + (v[4] if len(v) > 4 else 0), sum(v)
    res = None
    if _PREV_STAT:
        dt, di = tot - _PREV_STAT[0], idle - _PREV_STAT[1]
        if dt > 0:
            res = round(100.0 * (dt - di) / dt, 1)
    _PREV_STAT = (tot, idle)
    return res


def lire_hwmon():
    temps, fans = [], []
    for d in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        name = rd(d + "/name", "?")
        for f in sorted(glob.glob(d + "/temp*_input") + glob.glob(d + "/device/temp*_input")):
            c = to_int(rd(f))
            if c is None:
                continue
            c = c / 1000.0
            if c <= -40 or c >= 150:
                continue
            lab = rd(f.replace("_input", "_label")) or os.path.basename(f).replace("_input", "")
            temps.append({"capteur": name, "label": lab, "c": round(c, 1)})
        for f in sorted(glob.glob(d + "/fan*_input") + glob.glob(d + "/device/fan*_input")):
            v = to_int(rd(f))
            if v is None:
                continue
            lab = rd(f.replace("_input", "_label")) or \
                os.path.basename(f).replace("_input", "").replace("fan", "Ventilateur ")
            fans.append({"nom": "%s (%s)" % (lab, name), "rpm": v})
    m = re.search(r"speed:\s*(\d+)", rd("/proc/acpi/ibm/fan"))
    if m:
        fans.append({"nom": "Ventilateur (ThinkPad)", "rpm": int(m.group(1))})
    if not temps:
        for z in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
            c = to_int(rd(z + "/temp"))
            if c is not None and 0 < c / 1000.0 < 150:
                temps.append({"capteur": rd(z + "/type", "zone"), "label": os.path.basename(z),
                              "c": round(c / 1000.0, 1)})
    return temps, fans


def choisir_temp(temps, noms):
    for n in noms:
        v = [t["c"] for t in temps if t["capteur"] == n]
        if v:
            return max(v)
    return None


def temp_cpu(temps):
    """(température la plus chaude, vrai si elle vient bien du processeur).
    « Tctl » est décalé de 10 à 27 °C sur certains Ryzen : quand « Tdie » existe, c'est lui le vrai."""
    if any(t["label"] == "Tdie" for t in temps):
        temps = [t for t in temps if t["label"] != "Tctl"]
    t = choisir_temp(temps, ["coretemp", "k10temp", "zenpower", "cpu_thermal", "x86_pkg_temp"])
    if t is not None:
        return t, True
    return choisir_temp(temps, ["thinkpad", "acpitz"]), False   # température générale du PC


def nvidia():
    """Températures des cartes NVIDIA. Une carte endormie (PC portable) n'est pas réveillée pour rien."""
    if not have("nvidia-smi"):
        return []
    etats = [rd(f) for f in glob.glob("/sys/bus/pci/drivers/nvidia/*/power/runtime_status")]
    if etats and all(e == "suspended" for e in etats):
        return []
    if time.time() - _NV_CACHE["t"] > 1:
        o = run(["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"], timeout=4)
        _NV_CACHE.update({"t": time.time(), "temp": [x for x in map(to_int, o.splitlines()) if x is not None]})
    return _NV_CACHE["temp"]


def temp_gpu(temps):
    """(puce la plus chaude, point chaud ou mémoire le plus chaud), sur toutes les cartes graphiques."""
    g = [t for t in temps if t["capteur"] in ("amdgpu", "radeon", "nouveau")]
    points = [t["c"] for t in g if t["label"] in ("junction", "mem")]
    puces = [t["c"] for t in g if t["label"] not in ("junction", "mem")] + nvidia()
    return (max(puces) if puces else max(points) if points else None), (max(points) if points else None)


_LIVE = {"t": 0.0, "data": None}
_VERROU_LIVE = threading.Lock()


def lire_live():
    """Mesures en direct. Gardées 1 s : la checklist et le rapport ne faussent plus la charge CPU."""
    with _VERROU_LIVE:
        if _LIVE["data"] is None or time.monotonic() - _LIVE["t"] > 1.0:
            _LIVE["data"] = mesurer()
            _LIVE["t"] = time.monotonic()
        return _LIVE["data"]


def mesurer():
    temps, fans = lire_hwmon()
    cpu_t, cpu_sur = temp_cpu(temps)
    gpu_t, gpu_p = temp_gpu(temps)
    mi = {}
    for line in rd("/proc/meminfo").splitlines():
        p = line.split()
        if len(p) >= 2:
            mi[p[0].rstrip(":")] = to_int(p[1], 0) * 1024
    tot, av = mi.get("MemTotal", 0), mi.get("MemAvailable", 0)
    freqs = [to_int(rd(f)) for f in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
    freqs = [f for f in freqs if f]
    bat = None
    bs = glob.glob("/sys/class/power_supply/BAT*")
    if bs:
        p = bs[0]
        pw = to_int(rd(p + "/power_now"))
        bat = {"charge": to_int(rd(p + "/capacity")), "etat": ETATS_BAT.get(rd(p + "/status"), rd(p + "/status")),
               "watts": round(pw / 1e6, 1) if pw else None}
    return {
        "t": time.time(),
        "cpu_temp": cpu_t, "cpu_sur": cpu_sur, "gpu_temp": gpu_t, "gpu_point": gpu_p,
        "cpu_usage": cpu_usage(),
        "freq_mhz": round(sum(freqs) / len(freqs) / 1000) if freqs else None,
        "ram_pct": round(100.0 * (tot - av) / tot, 1) if tot else None,
        "ram_txt": "%s / %s" % (taille(tot - av), taille(tot)) if tot else "-",
        "temps": temps, "fans": fans, "batterie": bat,
    }


# --------------------------------------------------------------------------
# Checklist
# --------------------------------------------------------------------------


# Une solution simple pour chaque point à surveiller
EXPLICATIONS = {
    "Température du processeur": "La chaleur du processeur. Normal sous 80 °C.",
    "Température de la carte graphique": "La chaleur de la carte graphique. Normal sous 80 °C.",
    "Vitesse des ventilateurs": "Ils évacuent la chaleur. À l'arrêt quand le PC est froid, c'est normal.",
    "Mémoire utilisée": "La place pour les programmes ouverts. Presque pleine, le PC rame.",
    "Santé des disques (SMART)": "Le disque prévient lui-même s'il va lâcher.",
    "Espace libre sur le disque système": "Linux a besoin de place pour bien marcher.",
    "Espace libre des autres dossiers": "Un dossier plein empêche d'enregistrer des fichiers.",
    "Santé de la batterie": "Ce qu'il reste de sa capacité du début.",
    "Pilotes": "Les petits programmes qui font marcher chaque pièce du PC.",
    "Erreurs du noyau depuis le démarrage": "Des messages d'erreur du cœur de Linux. Quelques-uns, c'est courant.",
    "Services du système": "Les programmes de fond lancés au démarrage.",
    "Mises à jour": "Elles corrigent des failles et des bugs.",
    "Pare-feu": "Bloque les connexions non voulues.",
    "Test de la carte graphique": "La chaleur de la carte graphique en plein effort.",
    "Test du disque système": "La vitesse du disque où Linux est installé.",
    "Test de refroidissement": "La chaleur du processeur en plein effort.",
}
# Page qui montre le détail de chaque contrôle
PAGES = {
    "Température du processeur": "live",
    "Température de la carte graphique": "live",
    "Vitesse des ventilateurs": "live",
    "Mémoire utilisée": "ram",
    "Santé des disques (SMART)": "stockage",
    "Espace libre sur le disque système": "stockage",
    "Espace libre des autres dossiers": "stockage",
    "Santé de la batterie": "batterie",
    "Pilotes": "pilotes",
    "Erreurs du noyau depuis le démarrage": "peripheriques",
    "Services du système": "securite",
    "Mises à jour": "securite",
    "Pare-feu": "securite",
    "Test de la carte graphique": "outils",
    "Test du disque système": "outils",
    "Test de refroidissement": "outils",
}
CONSEILS = {
    "Température du processeur": "Enlève la poussière et dégage les aérations. Ferme les programmes lourds.",
    "Température de la carte graphique": "Dégage les aérations et vérifie que ses ventilateurs tournent.",
    "Vitesse des ventilateurs": "Écoute si un ventilateur tourne. Sinon, éteins le PC et vérifie son branchement.",
    "Mémoire utilisée": "Ferme les programmes inutiles. Si ça revient souvent, ajoute de la RAM.",
    "Santé des disques (SMART)": "Copie tes fichiers importants sur un autre disque et prévois de remplacer celui-ci.",
    "Espace libre sur le disque système": "Vide la corbeille, puis tape dans un terminal : sudo apt autoremove",
    "Espace libre des autres dossiers": "Supprime ou déplace les gros fichiers qui ne servent plus, puis vide la corbeille.",
    "Santé de la batterie": "L'autonomie a baissé. La batterie peut être remplacée ; si elle gonfle, n'utilise plus le PC.",
    "Pilotes": "Va dans la page « Réparer les pilotes ».",
    "Erreurs du noyau depuis le démarrage": "Le détail est dans la page « Périphériques et pilotes ». Un redémarrage en règle souvent une partie.",
    "Services du système": "Redémarre le PC. Si l'échec revient, cherche le nom du service sur internet.",
    "Mises à jour": "Ouvre « Mise à jour des logiciels » et installe tout.",
    "Pare-feu": "Pour l'activer, tape dans un terminal : sudo ufw enable",
    "Test de la carte graphique": "Ventile mieux le boîtier et enlève la poussière de la carte graphique. "
                                  "Vérifie que ses ventilateurs tournent.",
    "Test du disque système": "Ferme les logiciels qui utilisent le disque et recommence. S'il reste lent, sauvegarde tes "
                      "fichiers et envisage un SSD.",
    "Test de refroidissement": "Enlève la poussière. Si rien ne change, la pâte thermique est peut-être à refaire.",
}


def verdict(items):
    if not ETAT_SCAN["pret"]:
        return {"etat": "info", "titre": "Analyse en cours", "detail": "Le bilan arrive dans quelques secondes."}
    graves = sum(1 for i in items if i["etat"] == "bad")
    autres = sum(1 for i in items if i["etat"] == "warn")
    nv = sum(1 for i in items if i.get("nv"))
    if graves:
        return {"etat": "bad", "titre": "Problème à régler", "detail": "%d important(s), %d à surveiller" % (graves, autres)}
    if autres:
        return {"etat": "warn", "titre": "À surveiller", "detail": "%d point(s) à surveiller, rien de grave" % autres}
    if nv:
        return {"etat": "info", "titre": "Analyse incomplète",
                "detail": "Aucun problème trouvé, mais %d contrôle(s) non vérifié(s) (voir la checklist)" % nv}
    return {"etat": "ok", "titre": "Bon état", "detail": "Aucun problème détecté"}


def checklist():
    items = controles()
    for i in items:
        i["quoi"] = EXPLICATIONS.get(i["label"], "")
        i["page"] = PAGES.get(i["label"], "")
        i["quand"] = DATES_TESTS.get(i["label"], "")
        i["conseil"] = CONSEILS.get(i["label"], "") if i["etat"] in ("warn", "bad") else ""
    return {"items": items, "verdict": verdict(items), "astuces": RAW.get("astuces", []) if ETAT_SCAN["pret"] else []}


def controles():
    L = lire_live()
    items = []

    def add(label, etat, detail):
        # « nv » : contrôle important qui n'a pas pu être fait. Le bilan ne dit alors jamais « Bon état »
        items.append({"label": label, "etat": "info" if etat == "nv" else etat, "nv": etat == "nv", "detail": detail})

    t = L["cpu_temp"]
    if t is None:
        add("Température du processeur", "info", "Non transmise par le PC")
    else:
        add("Température du processeur", "ok" if t < 80 else ("warn" if t < 90 else "bad"), ("%s °C" % t).replace(".", ","))
    g = L["gpu_temp"]
    if g is not None:
        add("Température de la carte graphique", "ok" if g < 80 else ("warn" if g < 88 else "bad"), "%s °C" % g)
    if not L["fans"]:
        add("Vitesse des ventilateurs", "info", "Le PC ne la transmet pas à Linux (voir page En direct)")
    else:
        tournent = [f for f in L["fans"] if f["rpm"] > 0]
        # Une prise de carte mère vide indique 0 : on n'alerte que si RIEN ne tourne
        if not tournent and t is not None and t >= 65:
            add("Vitesse des ventilateurs", "warn", "Aucun ventilateur ne tourne alors que le PC chauffe")
        else:
            add("Vitesse des ventilateurs", "ok", ", ".join("%d tr/min" % f["rpm"] for f in tournent) or "À l'arrêt (le PC est froid)")
    r = L["ram_pct"]
    if r is not None:
        add("Mémoire utilisée", "ok" if r < 85 else ("warn" if r < 95 else "bad"), ("%s %%" % r).replace(".", ","))
    if not ETAT_SCAN["pret"]:
        add("Analyse complète", "info", "En cours...")
        return items
    sm, non_lus = RAW.get("smart", []), RAW.get("smart_non_lus", [])
    if sm or RAW.get("smart_alertes"):
        mauvais = [n for n, ok in sm if not ok]
        faibles = RAW.get("smart_alertes", [])
        if mauvais:
            add("Santé des disques (SMART)", "bad", "Problème sur %s : sauvegarde tes fichiers !" % ", ".join(mauvais))
        elif faibles:
            add("Santé des disques (SMART)", "warn", " ; ".join("%s : %s" % (n, ", ".join(a)) for n, a in faibles))
        elif non_lus:
            add("Santé des disques (SMART)", "nv", "Non lue sur %s, les autres sont OK" % ", ".join(non_lus))
        else:
            add("Santé des disques (SMART)", "ok", "Tous les disques sont OK")
    elif not IS_ROOT or not have("smartctl") or non_lus:
        add("Santé des disques (SMART)", "nv", "Non lue (droits admin ou smartmontools manquants)")
    rl = RAW.get("racine_libre")
    if rl is not None:
        add("Espace libre sur le disque système", "ok" if rl >= 15 else ("warn" if rl >= 5 else "bad"),
            "%d %% libre" % rl)
    if RAW.get("pleines"):
        add("Espace libre des autres dossiers", "bad" if any(p >= 98 for _, p in RAW["pleines"]) else "warn",
            " ; ".join("%s est plein à %d %%" % x for x in RAW["pleines"]))
    for b in RAW.get("batteries", []):
        if b["sante"] is not None:
            add("Santé de la batterie", "ok" if b["sante"] >= 70 else ("warn" if b["sante"] >= 40 else "bad"),
                "%d %% de la capacité d'origine" % b["sante"])
    sp = RAW.get("sans_pilote")
    if sp is None:
        add("Pilotes", "nv", "Impossible à vérifier (outil lspci absent)")
    else:
        add("Pilotes", "warn" if sp else "ok",
            ("%d appareil(s) sans pilote" % len(sp)) if sp else "Tous les appareils ont un pilote")
    en = RAW.get("erreurs_noyau")
    if en is None:
        add("Erreurs du noyau depuis le démarrage", "nv", "Non lues (droits administrateur nécessaires)")
    else:
        add("Erreurs du noyau depuis le démarrage", "ok" if en < 5 else ("warn" if en < 50 else "bad"),
            "%d%s" % (en, " (courant, sans gravité)" if 0 < en < 5 else ""))
    se = RAW.get("services_echec")
    if se is not None:
        add("Services du système", "warn" if se else "ok", ("En échec : " + ", ".join(se)) if se else "Tous OK")
    mj, age = RAW.get("maj"), RAW.get("maj_age")
    if mj is not None:
        if mj >= 50:
            add("Mises à jour", "warn", "%d en attente" % mj)
        elif mj:
            add("Mises à jour", "info", "%d en attente" % mj)
        elif age is None or age > 14:   # une vieille liste dit toujours « à jour »
            add("Mises à jour", "info", "Non vérifié : la liste des mises à jour est ancienne. Ouvre « Mise à jour des logiciels ».")
        else:
            add("Mises à jour", "ok", "À jour")
    pf = RAW.get("parefeu")
    if pf in ("Activé", "Désactivé"):
        add("Pare-feu", "ok" if pf == "Activé" else "warn", pf)
    elif RAW.get("ufw"):
        add("Pare-feu", "nv", "Non lu (droits administrateur nécessaires)")
    fr = TEST_FROID["resultat"]
    if fr:
        add("Test de refroidissement", fr["etat"], fr["detail"])
    if TEST_GPU["resultat"]:
        add("Test de la carte graphique", TEST_GPU["resultat"]["etat"], TEST_GPU["resultat"]["detail"])
    if TEST_DISQUE["resultat"] and TEST_DISQUE["resultat"]["etat"] != "info":
        add("Test du disque système", TEST_DISQUE["resultat"]["etat"], TEST_DISQUE["resultat"]["detail"])
    if not IS_ROOT:
        add("Droits administrateur", "info", "Lancé sans mot de passe : certaines vérifications manquent")
    return items


# --------------------------------------------------------------------------
# Résultats des tests : gardés 7 jours sur la clé, un fichier par PC
# --------------------------------------------------------------------------
DATES_TESTS = {}


def f_tests():
    return os.path.join(RAPPORTS, "tests-linux-%s.json" % id_pc())


def garder_test(label):
    DATES_TESTS[label] = datetime.now().strftime("%d/%m/%Y %H:%M")
    d = {"dates": DATES_TESTS, "froid": TEST_FROID["resultat"], "gpu": TEST_GPU["resultat"],
         "disque": TEST_DISQUE["resultat"], "disque_lignes": TEST_DISQUE["lignes"]}
    try:
        os.makedirs(RAPPORTS, exist_ok=True)
        with open(f_tests(), "w", encoding="utf-8") as f:
            json.dump(d, f, ensure_ascii=False)
        rendre_a_l_utilisateur(f_tests())
    except OSError:
        pass   # clé en lecture seule


def reprendre_tests():
    try:
        d = json.loads(rd(f_tests()) or "{}")
        for label, cle, test in (("Test de refroidissement", "froid", TEST_FROID), ("Test de la carte graphique", "gpu", TEST_GPU),
                                 ("Test du disque système", "disque", TEST_DISQUE)):
            quand = d.get("dates", {}).get(label)
            r = d.get(cle)
            if not quand or not r or r.get("etat") not in ("ok", "warn", "bad", "info") or not isinstance(r.get("detail"), str):
                continue
            if (datetime.now() - datetime.strptime(quand, "%d/%m/%Y %H:%M")).days < 7:
                test["resultat"], DATES_TESTS[label] = r, quand
                if cle == "disque":
                    test["lignes"] = [x for x in d.get("disque_lignes") or [] if {"label", "etat", "detail"} <= set(x)]
    except Exception:
        log_erreur("tests gardés")


# --------------------------------------------------------------------------
# Test de refroidissement
# --------------------------------------------------------------------------
TEST_FROID = {"en_cours": False, "reste": 0, "temp": None, "depart": None, "max": None, "message": "", "resultat": None}
_STOP_FROID = threading.Event()
# Double sécurité : chaque processus s'arrête seul à l'heure prévue, ou si l'appli disparaît
_TRAVAIL = ("import os,sys,time\nfin=time.monotonic()+float(sys.argv[1]);p=os.getppid();x=1.1\n"
            "while time.monotonic()<fin and os.getppid()==p:\n for i in range(200000): x=(x*1.7+i)%97.3\n")
TEMP_STOP = 95


def juger_froid(maxi, arret):
    m = "%d °C au maximum" % round(maxi)
    if arret:
        return {"etat": "bad", "detail": "Trop chaud, test arrêté par sécurité (%s)" % m}
    if maxi >= 90:
        return {"etat": "warn", "detail": "Chaud en plein effort (%s)" % m}
    return {"etat": "ok", "detail": ("Correct" if maxi >= 80 else "Très bon") + " (%s)" % m}


def lancer_test_froid(duree=60, pas=1.0):
    t0 = lire_live()["cpu_temp"]
    if t0 is None or not lire_live().get("cpu_sur", True):
        return {"ok": False, "message": "La température du processeur n'est pas lue sur ce PC : test impossible."}
    with VERROU:
        if TEST_FROID["en_cours"] or TEST_GPU["en_cours"]:
            return {"ok": False, "message": "Le test est déjà en cours."}
        TEST_FROID.update(en_cours=True, reste=duree, temp=t0, depart=t0, max=t0, message="", resultat=None)
    _STOP_FROID.clear()

    def tache():
        procs, arret, perdu, mesures, bouge = [], False, False, 0, False
        try:
            for _ in range(os.cpu_count() or 1):
                procs.append(subprocess.Popen([sys.executable, "-I", "-c", _TRAVAIL, str(duree + 5)],
                                              preexec_fn=lambda: os.nice(10)))
            fin = time.monotonic() + duree
            while time.monotonic() < fin and not _STOP_FROID.wait(pas):
                t = lire_live()["cpu_temp"]
                if t is None:
                    perdu = True
                    break
                mesures, bouge = mesures + 1, bouge or t != t0
                TEST_FROID.update(temp=t, max=max(TEST_FROID["max"], t), reste=max(0, round(fin - time.monotonic())))
                if t >= TEMP_STOP:
                    arret = True
                    break
        except Exception:
            log_erreur("test de refroidissement")
            perdu = True
        finally:
            for p in procs:
                p.kill()
            for p in procs:
                p.wait()
            if perdu:
                TEST_FROID["message"] = "Test arrêté : la température n'est plus lue."
            elif _STOP_FROID.is_set() and not arret:
                TEST_FROID["message"] = "Test arrêté."
            elif mesures >= 10 and not bouge:
                TEST_FROID["resultat"] = {"etat": "info", "detail": "Test non valable : la température lue ne bouge pas, "
                                                                    "le capteur est peut-être bloqué."}
            else:
                TEST_FROID["resultat"] = juger_froid(TEST_FROID["max"], arret)
                garder_test("Test de refroidissement")
            TEST_FROID["en_cours"] = False

    threading.Thread(target=tache, daemon=True).start()
    return {"ok": True, "message": "Test lancé."}


# --------------------------------------------------------------------------
# Test de la carte graphique : une page du navigateur la fait travailler, l'appli surveille la température
# --------------------------------------------------------------------------
TEST_GPU = {"en_cours": False, "reste": 0, "temp": None, "max": None, "message": "", "resultat": None}
_GPU = {"vu": 0.0, "stop": False, "fini": True}
F_GPU = os.path.join(RACINE, "outils", "gpu.html")
TEMP_STOP_GPU = 88     # puce de la carte
TEMP_STOP_POINT = 110  # point chaud et mémoire : normalement 10 à 25 °C plus chauds que la puce


def charge_gpu():
    """Utilisation de la carte la plus occupée, en % (None si le pilote ne la donne pas)."""
    v = [to_int(rd(f)) for f in glob.glob("/sys/class/drm/card*/device/gpu_busy_percent")]
    if have("nvidia-smi"):
        v += [to_int(x) for x in run(["nvidia-smi", "--query-gpu=utilization.gpu", "--format=csv,noheader,nounits"],
                                     timeout=4).splitlines()]
    v = [x for x in v if x is not None]
    return max(v) if v else None


def juger_gpu(maxi, arret, effort, duree):
    if arret:
        return {"etat": "bad", "detail": "Trop chaud, test arrêté par sécurité (%d °C au maximum)" % round(maxi)}
    if effort is not None and effort < duree / 2:
        return {"etat": "info", "detail": "Test non valable : la carte graphique n'a pas assez travaillé. "
                                          "Garde la page du test visible et recommence."}
    mot = "Chaud en plein effort" if maxi >= 83 else "Correct" if maxi >= 75 else "Très bon"
    return {"etat": "warn" if maxi >= 83 else "ok", "detail": "%s (%d °C au maximum)" % (mot, round(maxi))}


def lancer_test_gpu(duree=60, pas=1.0, attente=20):
    t0 = lire_live()["gpu_temp"]
    if t0 is None:
        return {"ok": False, "message": "La température de la carte graphique n'est pas lue sur ce PC : test impossible."}
    with VERROU:
        if TEST_GPU["en_cours"] or TEST_FROID["en_cours"]:
            return {"ok": False, "message": "Le test est déjà en cours."}
        TEST_GPU.update(en_cours=True, reste=duree, temp=t0, max=t0, message="", resultat=None)
        _GPU.update(vu=0.0, stop=False, fini=False)

    def tache():
        debut, fin, arret, message, effort, mesure = time.monotonic(), None, False, "", 0.0, False
        try:
            while True:
                time.sleep(pas)
                la = time.monotonic()
                if _GPU["stop"]:
                    message = "Test arrêté."
                    break
                if not _GPU["vu"]:
                    if la - debut > attente:
                        message = "La page du test ne s'est pas ouverte."
                        break
                    continue
                if fin is None:
                    fin = la + duree
                if la - _GPU["vu"] > 5:
                    message = "La page du test a été fermée ou cachée. Garde-la visible et recommence."
                    break
                L, ch = lire_live(), charge_gpu()
                t, point = L["gpu_temp"], L.get("gpu_point")
                if t is None:
                    message = "Test arrêté : la température n'est plus lue."
                    break
                if ch is not None:
                    mesure = True
                    effort += pas if ch >= 50 else 0
                TEST_GPU.update(temp=t, max=max(TEST_GPU["max"], t), reste=max(0, round(fin - la)))
                if t >= TEMP_STOP_GPU or (point or 0) >= TEMP_STOP_POINT:
                    TEST_GPU["max"] = max(TEST_GPU["max"], point if (point or 0) >= TEMP_STOP_POINT else t)
                    arret = True
                    break
                if la >= fin:
                    break
        except Exception:
            log_erreur("test de la carte graphique")
            message = "Le test a échoué."
        TEST_GPU["message"] = message
        if not message:
            TEST_GPU["resultat"] = juger_gpu(TEST_GPU["max"], arret, effort if mesure else None, duree)
            garder_test("Test de la carte graphique")
        _GPU["fini"] = True
        TEST_GPU["en_cours"] = False

    threading.Thread(target=tache, daemon=True).start()
    return {"ok": True, "message": "Test lancé."}


def etat_gpu(cachee, langue):
    """Appelé chaque seconde par la page : c'est aussi la preuve qu'elle est ouverte et visible."""
    if not cachee:
        _GPU["vu"] = time.monotonic()
    return {"heure": int(time.time() * 1000), "temp": TEST_GPU["temp"], "reste": TEST_GPU["reste"],
            "fini": _GPU["fini"], "langue": langue}


# --------------------------------------------------------------------------
# Test du disque : fichier temporaire, déjà effacé du dossier pendant le test
# --------------------------------------------------------------------------
TEST_DISQUE = {"en_cours": False, "lignes": [], "resultat": None}
BLOC = 8 << 20


def mesurer_disque(dossier="/var/tmp", mo=512, maxi=12.0, petits=3.0):
    if shutil.disk_usage(dossier).free < 2 << 30:
        return {"erreur": "Pas assez de place : il faut 2 Go libres."}
    chemin = os.path.join(dossier, "diagnostic-pc-" + secrets.token_hex(8))
    base = os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
    direct = True   # O_DIRECT : sans la mémoire cache de Linux, sinon on mesure la RAM
    try:
        fd = os.open(chemin, base | os.O_DIRECT, 0o600)
    except OSError:
        direct = False
        fd = os.open(chemin, base, 0o600)
    try:
        os.unlink(chemin)
        with mmap.mmap(-1, BLOC) as tampon:
            tampon.write(os.urandom(BLOC))
            t, fait = time.monotonic(), 0
            while fait < mo << 20 and (time.monotonic() - t < maxi or not fait):
                fait += os.pwrite(fd, tampon, fait)
            os.fsync(fd)
            ecriture = fait / 1e6 / (time.monotonic() - t)
            if not direct:
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
            t, lu = time.monotonic(), 0
            while lu < fait and (time.monotonic() - t < maxi or not lu):
                n = os.preadv(fd, [tampon], lu)
                if not n:
                    break
                lu += n
            lecture = lu / 1e6 / (time.monotonic() - t)
            if not direct:
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
            places, nb, t = fait // 4096, 0, time.monotonic()
            with memoryview(tampon) as vue, vue[:4096] as page:
                while time.monotonic() - t < petits:
                    os.preadv(fd, [page], secrets.randbelow(places) * 4096)
                    nb += 1
            return {"ecriture": ecriture, "lecture": lecture, "petits": nb * 4096 / 1e6 / (time.monotonic() - t)}
    finally:
        os.close(fd)


def juger_disque(lecture):
    if lecture >= 1500:
        return {"etat": "ok", "detail": "Très rapide (niveau SSD NVMe)"}
    if lecture >= 300:
        return {"etat": "ok", "detail": "Rapide (niveau SSD)"}
    if lecture >= 60:
        return {"etat": "info", "detail": "Normal pour un disque dur, lent pour un SSD"}
    return {"etat": "warn", "detail": "Lent"}


def tester_disque():
    with VERROU:
        if TEST_DISQUE["en_cours"]:
            return {"ok": False, "message": "Le test est déjà en cours."}
        TEST_DISQUE["en_cours"] = True
    try:
        m = mesurer_disque()
    except OSError:
        log_erreur("test du disque")
        m = {"erreur": "Le test du disque a échoué."}
    finally:
        TEST_DISQUE["en_cours"] = False
    if "erreur" in m:
        TEST_DISQUE.update(lignes=[], resultat=None)
        return {"ok": False, "message": m["erreur"]}
    TEST_DISQUE["resultat"] = juger_disque(m["lecture"])
    TEST_DISQUE["lignes"] = [
        {"label": "Lecture", "etat": "info", "detail": "%d Mo/s" % round(m["lecture"])},
        {"label": "Écriture", "etat": "info", "detail": "%d Mo/s" % round(m["ecriture"])},
        {"label": "Petits fichiers", "etat": "info", "detail": ("%.1f Mo/s" % m["petits"]).replace(".", ",")},
        dict(TEST_DISQUE["resultat"], label="Verdict")]
    garder_test("Test du disque système")
    return {"ok": True}


# --------------------------------------------------------------------------
# Test de connexion
# --------------------------------------------------------------------------
TEST_NET = {"lignes": []}


def lire_ping(sortie):
    temps = [float(x) for x in re.findall(r"time[=<]([\d.]+)", sortie)]
    m = re.search(r"([\d.]+)% packet loss", sortie)
    gigue = sum(abs(b - a) for a, b in zip(temps, temps[1:])) / (len(temps) - 1) if len(temps) > 1 else 0
    return {"perte": float(m.group(1)) if m else 100.0, "moy": sum(temps) / len(temps) if temps else None, "gigue": gigue}


def ligne_ping(nom, m, limite):
    if m["perte"] >= 100 or m["moy"] is None:
        return {"label": nom, "etat": "warn", "detail": "Aucune réponse (coupure, ou réponse bloquée par le réseau)"}
    etat = "bad" if m["perte"] >= 10 else "warn" if m["perte"] > 0 or m["moy"] > limite else "ok"
    return {"label": nom, "etat": etat, "detail": "%d ms, variation %d ms, %d %% de perte" % (
        round(m["moy"]), round(m["gigue"]), round(m["perte"]))}


def tester_connexion():
    if not have("ping"):
        return {"lignes": [{"label": "Test de connexion", "etat": "info",
                            "detail": "Outil absent. Installe-le : sudo apt install iputils-ping"}]}

    def ping(adresse):
        return lire_ping(run(["ping", "-n", "-c", "10", "-i", "0.2", "-W", "1", adresse], timeout=20))

    try:
        box = json.loads(run(["ip", "-j", "route", "show", "default"]) or "[]")[0].get("gateway")
    except (ValueError, IndexError):
        box = None
    lignes, mb = [], None
    if box:
        mb = ping(box)
        lignes.append(ligne_ping("PC vers la box", mb, 15))
    else:
        lignes.append({"label": "PC vers la box", "etat": "bad", "detail": "Aucune box trouvée"})
    mi = ping("1.1.1.1")
    lignes.append(ligne_ping("PC vers internet", mi, 60))
    t = time.monotonic()
    try:
        socket.getaddrinfo("www.wikipedia.org", 443)
        ms = round((time.monotonic() - t) * 1000)
        lignes.append({"label": "Recherche d'un site (DNS)", "etat": "warn" if ms > 300 else "ok", "detail": "%d ms" % ms})
    except OSError:
        lignes.append({"label": "Recherche d'un site (DNS)", "etat": "bad", "detail": "Échec : le site n'a pas été trouvé"})
    if mb and mb["perte"] < 100 and (mb["perte"] > 0 or (mb["moy"] or 0) > 15):
        lignes.append({"label": "Conseil", "etat": "info",
                       "detail": "Le souci est entre le PC et la box : essaie un câble ou rapproche-toi du Wi-Fi."})
    elif mb and mb["perte"] == 0 and 0 < mi["perte"] < 100:
        lignes.append({"label": "Conseil", "etat": "info",
                       "detail": "La box répond bien : le souci vient plutôt de la ligne ou de l'opérateur. Redémarre la box."})
    TEST_NET["lignes"] = lignes
    return TEST_NET


# --------------------------------------------------------------------------
# Réglages d'apparence et résumé à copier
# --------------------------------------------------------------------------
CHOIX = {"theme": ("pc", "sombre", "clair"), "couleur": ("noir", "bleu", "violet"), "langue": ("pc", "fr", "en")}
F_REGLAGES = os.path.join(RAPPORTS, "reglages-linux.json")


def lire_reglages():
    try:
        lu = json.loads(rd(F_REGLAGES) or "{}")
    except ValueError:
        lu = {}
    lu = lu if isinstance(lu, dict) else {}
    return {k: lu[k] if lu.get(k) in v else v[0] for k, v in CHOIX.items()}


def changer_reglages(data):
    r = lire_reglages()
    r.update({k: data[k] for k, v in CHOIX.items() if data.get(k) in v})
    try:
        os.makedirs(RAPPORTS, exist_ok=True)
        with open(F_REGLAGES, "w", encoding="utf-8") as f:
            json.dump(r, f)
        rendre_a_l_utilisateur(F_REGLAGES)
    except OSError:
        pass
    return r


def texte_resume(langue="fr"):
    """Texte court à coller dans un message, sans info privée."""
    T = Traducteur(langue)
    c = checklist()
    L = ["Diagnostic PC du %s : %s (%s)" % (datetime.now().strftime("%d/%m/%Y"), c["verdict"]["titre"], c["verdict"]["detail"])]
    kv = {s["id"]: dict(map(tuple, s["kv"])) for s in ETAT_SCAN["sections"]}
    tab = {s["id"]: {t["titre"]: t["rows"] for t in s["tables"]} for s in ETAT_SCAN["sections"]}
    m = kv.get("machine", {})
    L += ["PC : %s %s" % (m.get("Fabricant", "-"), m.get("Modèle", "-")),
          "Système : " + kv.get("systeme", {}).get("Système", "-"),
          "Processeur : " + kv.get("cpu", {}).get("Modèle", "-"),
          "RAM : " + kv.get("ram", {}).get("RAM totale", "-")]
    L += ["Carte graphique : " + r[0] for r in tab.get("gpu", {}).get("Cartes graphiques", [])]
    L += ["Disque : %s, %s, %s" % (r[1], r[2], r[3]) for r in tab.get("stockage", {}).get("Disques", [])]
    L += ["- %s : %s" % (i["label"], i["detail"]) for i in c["items"] if i["etat"] in ("warn", "bad")]
    L += ["- " + a["reglage"] for a in c["astuces"]]
    prives = infos_privees()
    return "\n".join(masquer_prive(T(x), prives) for x in L)


# --------------------------------------------------------------------------
# Pilotes (outil officiel ubuntu-drivers)
# --------------------------------------------------------------------------
JOB = {"en_cours": False, "sortie": "", "fini": False, "code": None}


def pilotes_liste():
    if not have("ubuntu-drivers"):
        return {"ok": False, "sortie": "L'outil ubuntu-drivers n'est pas présent sur ce système.\n"
                                       "Ouvre plutôt « Logiciels et mises à jour » > onglet « Pilotes additionnels »."}
    o = run(["ubuntu-drivers", "devices"], timeout=60)
    return {"ok": True, "sortie": o.strip() or "Aucun pilote supplémentaire recommandé : tout est déjà en place."}


def pilotes_installer():
    if not IS_ROOT:
        return {"ok": False, "message": "Il faut lancer l'appli avec le mot de passe administrateur."}
    if not have("ubuntu-drivers"):
        return {"ok": False, "message": "L'outil ubuntu-drivers n'est pas présent sur ce système."}

    with VERROU:
        if JOB["en_cours"]:
            return {"ok": False, "message": "Une installation est déjà en cours."}
        JOB.update({"en_cours": True, "fini": False, "sortie": "", "code": None})

    def tache():
        # Session à part et sortie dans un fichier : fermer le terminal, ou même l'appli, n'interrompt jamais
        # l'installation (une installation coupée peut laisser le système à moitié configuré).
        try:
            with tempfile.TemporaryFile() as sortie:
                p = subprocess.Popen(["ubuntu-drivers", "install"], stdin=subprocess.DEVNULL, stdout=sortie,
                                     stderr=subprocess.STDOUT, start_new_session=True,
                                     env=dict(ENV_C, DEBIAN_FRONTEND="noninteractive"))
                while True:
                    fini = p.poll() is not None
                    taille_f = os.fstat(sortie.fileno()).st_size
                    debut = max(0, taille_f - 20000)
                    JOB["sortie"] = os.pread(sortie.fileno(), 20000, debut).decode("utf-8", "replace")
                    if fini:
                        break
                    time.sleep(0.5)
            JOB["code"] = p.returncode
        except Exception as e:
            JOB["sortie"] += "\nErreur : %s" % e
            JOB["code"] = -1
        JOB.update({"en_cours": False, "fini": True})

    threading.Thread(target=tache, daemon=True).start()
    return {"ok": True, "message": "Installation lancée."}


# --------------------------------------------------------------------------
# Export HTML
# --------------------------------------------------------------------------


def nombre(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def svg_courbe(hist, T=str):
    hist = [h for h in hist or [] if isinstance(h, dict)]
    if not hist or len(hist) < 2:
        return ""
    W, Hh, n = 900, 240, len(hist)

    def pts(cle, vmax):
        out = []
        for i, h in enumerate(hist):
            v = h.get(cle)
            if nombre(v) is not None:
                out.append("%.1f,%.1f" % (i * W / (n - 1), Hh - min(v, vmax) / vmax * Hh))
        return " ".join(out)

    rpm_max = max([nombre(h.get("fan")) or 0 for h in hist] + [1000]) * 1.2
    lignes = ""
    for cle, vmax, coul, dash in (("cpu_temp", 100, "#111", ""), ("cpu_usage", 100, "#888", "6 4"),
                                  ("fan", rpm_max, "#2563eb", "")):
        p = pts(cle, vmax)
        if p:
            lignes += '<polyline fill="none" stroke="%s" stroke-width="2" stroke-dasharray="%s" points="%s"/>' % (
                coul, dash, p)
    return ('<svg viewBox="0 0 %d %d" style="width:100%%;height:auto;border:1px solid #ddd;border-radius:8px">%s</svg>'
            '<p class="leg"><b style="color:#111">━ %s</b> &nbsp; <b style="color:#888">┅ %s</b> &nbsp; '
            '<b style="color:#2563eb">━ %s</b></p>') % (W, Hh, lignes, T("Température CPU (°C)"),
                                                        T("Utilisation CPU (%)"), T("Ventilateur (tr/min)"))


EXPORTS = {}      # nom du rapport -> chemin réel (seuls ces fichiers peuvent être rouverts)


PRIVES = ("Nom du PC", "Wi-Fi connecté", "DNS", "Box / passerelle")


def infos_privees():
    """Nom du PC et de l'utilisateur, nom du Wi-Fi : à cacher dans un rapport partagé."""
    mots = [socket.gethostname(), os.environ.get("SUDO_USER") or os.environ.get("USER")]
    for s in ETAT_SCAN["sections"]:
        mots += [str(v) for k, v in s["kv"] if k == "Wi-Fi connecté"]
    return [m for m in mots if m and m not in ("root", "localhost", "(caché)")]


def exporter(hist, masquer=False, langue="fr"):
    T = Traducteur(langue)
    nom = "Diagnostic-Linux_%s_%s.html" % (
        "partage" if masquer else (re.sub(r"[^A-Za-z0-9_-]", "", socket.gethostname()) or "PC"),
        datetime.now().strftime("%Y-%m-%d_%H-%M-%S"))

    prives = infos_privees() if masquer else []

    def e(x):   # masqué valeur par valeur, avant la mise en page : un PC nommé « table » ne casse plus le rapport
        return H.escape(masquer_prive(T(x), prives) if masquer else T(x))

    corps = "<h1>%s</h1><p>%s</p>" % (e("Diagnostic PC (Linux)"), e(datetime.now().strftime("Rapport du %d/%m/%Y à %H:%M")))
    c = checklist()
    corps += "<h2>%s</h2><p>%s</p>" % (e("Bilan : " + c["verdict"]["titre"]), e(c["verdict"]["detail"]))
    corps += "<h2>Checklist</h2><table>"
    sym = {"ok": "✔", "warn": "!", "bad": "✖", "info": "i"}
    for it in c["items"]:
        corps += '<tr class="%s"><td>%s</td><td>%s</td><td>%s</td></tr>' % (
            it["etat"], sym[it["etat"]], e(it["label"]),
            e(it["detail"]) + ("<br><b>%s</b> %s<br><b>%s</b> %s" % (e("C'est quoi ?"), e(it["quoi"]), e("Que faire :"), e(it["conseil"])) if it["conseil"] else ""))
    corps += "</table>"
    if c["astuces"]:
        corps += "<h2>%s</h2><table>" % e("Réglages à améliorer (rien de cassé)")
        corps += "".join("<tr><th>%s</th><td>%s<br><b>%s</b> %s</td></tr>" % (
            e(a["reglage"]), e(a["quoi"]), e("Que faire ?"), e(a["faire"])) for a in c["astuces"]) + "</table>"
    ev = ETAT_SCAN["evolution"]
    if ev and ev["lignes"]:
        corps += "<h2>%s</h2><table>" % e("Évolution depuis le " + ev["depuis"])
        corps += "".join("<tr><th>%s</th><td>%s</td><td>%s</td><td>%s</td></tr>" % (
            e(x["mesure"]), e(x["avant"]), e(x["maintenant"]), e(x["ecart"])) for x in ev["lignes"]) + "</table>"
    for titre, test in (("Test de connexion", TEST_NET), ("Test du disque système", TEST_DISQUE)):
        if test["lignes"]:
            corps += "<h2>%s</h2><table>" % e(titre)
            corps += "".join("<tr><th>%s</th><td>%s</td></tr>" % (e(x["label"]), e(x["detail"])) for x in test["lignes"])
            corps += "</table>"
    if hist:
        corps += "<h2>%s</h2>" % e("Courbe (dernières mesures)") + svg_courbe(hist, T)
    L = lire_live()
    corps += "<h2>%s</h2><table>" % e("Capteurs au moment du rapport")
    for t in L["temps"]:
        corps += "<tr><td>%s</td><td>%s</td><td>%s °C</td></tr>" % (e(t["capteur"]), e(t["label"]), t["c"])
    for f in L["fans"]:
        corps += "<tr><td>%s</td><td>%s</td><td>%s</td></tr>" % (e("Ventilateur"), e(f["nom"]), e("%s tr/min" % f["rpm"]))
    if not L["fans"]:
        corps += "<tr><td>%s</td><td colspan=2>%s</td></tr>" % (e("Ventilateur"), e("Vitesse non transmise par le PC"))
    corps += "</table>"
    for s in ETAT_SCAN["sections"]:
        corps += "<h2>%s</h2>" % e(s["titre"])
        if s["kv"]:
            corps += "<table>" + "".join("<tr><th>%s</th><td>%s</td></tr>" % (e(k), e("[masqué]") if masquer and k in PRIVES else e(str(v))) for k, v in s["kv"]) \
                     + "</table>"
        for t in s["tables"]:
            corps += "<h3>%s</h3><table><tr>%s</tr>" % (e(t["titre"]), "".join("<th>%s</th>" % e(c) for c in t["cols"]))
            corps += "".join("<tr>%s</tr>" % "".join("<td>%s</td>" % e(str(c)) for c in r) for r in t["rows"])
            corps += "</table>"
        for n in s["notes"]:
            corps += '<p class="note">%s</p>' % e(n)
    page = ("<!DOCTYPE html><html lang='@@LANGUE@@'><head><meta charset='utf-8'><title>Diagnostic Linux</title><style>"
            "body{font:15px/1.5 system-ui,sans-serif;max-width:1000px;margin:30px auto;padding:0 16px;color:#111}"
            "h1{margin-bottom:0}h2{margin-top:32px;border-bottom:2px solid #111;padding-bottom:4px}"
            "table{border-collapse:collapse;width:100%;margin:8px 0}td,th{border:1px solid #ddd;padding:6px 8px;"
            "text-align:left;vertical-align:top}th{background:#f4f4f5;width:30%}.note{color:#666}"
            "tr.ok td:first-child{color:#16a34a;font-weight:bold}tr.warn td:first-child{color:#ca8a04;font-weight:bold}"
            "tr.bad td:first-child{color:#dc2626;font-weight:bold}tr.info td:first-child{color:#2563eb}"
            ".leg{font-size:13px}</style></head><body>@@CORPS@@</body></html>").replace("@@LANGUE@@", langue).replace("@@CORPS@@", corps)
    chemin = os.path.join(RAPPORTS, nom)
    try:
        os.makedirs(RAPPORTS, exist_ok=True)
        with open(chemin, "w", encoding="utf-8") as f:
            f.write(page)
    except Exception:
        # Clé en lecture seule : dossier temporaire neuf, au nom imprévisible
        dossier = tempfile.mkdtemp(prefix="diagnostic-pc-")
        os.chmod(dossier, 0o755)
        chemin = os.path.join(dossier, nom)
        with open(chemin, "w", encoding="utf-8") as f:
            f.write(page)
    rendre_a_l_utilisateur(chemin)
    EXPORTS[nom] = chemin
    return {"ok": True, "fichier": nom, "chemin": chemin}


# --------------------------------------------------------------------------
# Serveur web local
# --------------------------------------------------------------------------
with open(os.path.join(BASE, "interface.html"), encoding="utf-8") as _f:
    PAGE = _f.read()


def langue_de(q):
    return "en" if q.get("langue") == ["en"] else "fr"


class Gestion(BaseHTTPRequestHandler):
    server_version = "DiagPC"

    def log_message(self, *a):
        pass

    def envoyer(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False)
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(body)

    def autorise(self, q):
        hote = self.headers.get("Host", "")
        if hote not in ("127.0.0.1:%d" % PORT, "localhost:%d" % PORT):
            return False
        return secrets.compare_digest(q.get("k", [""])[0], TOKEN)

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if not self.autorise(q):
            return self.envoyer(403, {"erreur": "accès refusé"})
        p = u.path
        try:
            if p == "/":
                return self.envoyer(200, PAGE, "text/html; charset=utf-8")
            if p == "/api/scan":
                with VERROU:
                    return self.envoyer(200, dict(ETAT_SCAN, root=IS_ROOT, version=VERSION))
            if p == "/api/live":
                return self.envoyer(200, lire_live())
            if p == "/api/checklist":
                return self.envoyer(200, checklist())
            if p == "/api/resume" and not ETAT_SCAN["pret"]:
                return self.envoyer(200, {"texte": None})
            if p == "/api/resume":
                return self.envoyer(200, {"texte": texte_resume(langue_de(q))})
            if p == "/api/reglages":
                return self.envoyer(200, lire_reglages())
            if p == "/api/langue":
                return self.envoyer(200, rd(F_LANGUE) or "null")
            if p == "/gpu":
                return self.envoyer(200, rd(F_GPU), "text/html; charset=utf-8")
            if p == "/api/gpu/etat":
                return self.envoyer(200, etat_gpu(q.get("cache") == ["1"], langue_de(q)))
            if p == "/api/outils":
                L = lire_live()
                return self.envoyer(200, {"froid": TEST_FROID, "net": TEST_NET, "gpu": TEST_GPU, "disque": TEST_DISQUE,
                                          "mesurable": L["cpu_temp"] is not None and L["cpu_sur"], "page_gpu": os.path.isfile(F_GPU),
                                          "gpu_mesurable": L["gpu_temp"] is not None})
            if p == "/api/pilotes/etat":
                return self.envoyer(200, JOB)
            if p == "/rapport":
                chemin = EXPORTS.get(q.get("f", [""])[0])
                if chemin and os.path.isfile(chemin):
                    with open(chemin, encoding="utf-8") as f:
                        return self.envoyer(200, f.read(), "text/html; charset=utf-8")
                return self.envoyer(404, {"erreur": "rapport introuvable"})
        except Exception:
            log_erreur("GET " + p)
            return self.envoyer(500, {"erreur": "erreur interne"})
        return self.envoyer(404, {"erreur": "introuvable"})

    def do_POST(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if not self.autorise(q):
            return self.envoyer(403, {"erreur": "accès refusé"})
        n = min(to_int(self.headers.get("Content-Length"), 0) or 0, 2_000_000)
        try:
            data = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            data = {}
        p = u.path
        try:
            if p == "/api/rescan":
                demander_scan()
                return self.envoyer(200, {"ok": True})
            if p == "/api/export" and not ETAT_SCAN["pret"]:
                return self.envoyer(200, {"ok": False, "message": "Attends la fin de l'analyse."})
            if p == "/api/export":
                data = data if isinstance(data, dict) else {}
                hist = data.get("historique")
                return self.envoyer(200, exporter(hist if isinstance(hist, list) else [],
                                                  masquer=data.get("masquer") is True,
                                                  langue="en" if data.get("langue") == "en" else "fr"))
            if p == "/api/reglages":
                return self.envoyer(200, changer_reglages(data if isinstance(data, dict) else {}))
            if p == "/api/froid/lancer":
                return self.envoyer(200, lancer_test_froid())
            if p == "/api/froid/arreter":
                _STOP_FROID.set()
                return self.envoyer(200, {"ok": True})
            if p == "/api/gpu/lancer":
                return self.envoyer(200, lancer_test_gpu())
            if p == "/api/gpu/arreter":
                _GPU["stop"] = True
                return self.envoyer(200, {"ok": True})
            if p == "/api/disque":
                return self.envoyer(200, tester_disque())
            if p == "/api/connexion":
                return self.envoyer(200, tester_connexion())
            if p == "/api/pilotes/liste":
                return self.envoyer(200, pilotes_liste())
            if p == "/api/pilotes/installer":
                return self.envoyer(200, pilotes_installer())
            if p == "/api/quitter":
                if JOB["en_cours"]:
                    return self.envoyer(200, {"ok": False, "message":
                                              "Installation de pilotes en cours : attends la fin avant de quitter."})
                self.envoyer(200, {"ok": True})
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return
        except Exception:
            log_erreur("POST " + p)
            return self.envoyer(500, {"erreur": "erreur interne"})
        return self.envoyer(404, {"erreur": "introuvable"})


ARRET = threading.Event()


def signal_recu(*_):
    """Terminal fermé ou Ctrl + C : on s'arrête, mais jamais au milieu d'une installation de pilote."""
    ARRET.set()


def surveiller_arret(srv):
    ARRET.wait()
    while JOB["en_cours"]:
        time.sleep(0.5)
    srv.shutdown()


def surveiller_lanceur(pid, srv):
    """Arrête l'appli quand la fenêtre du terminal est fermée (sinon elle resterait ouverte en administrateur)."""
    while os.path.exists("/proc/%d" % pid):
        time.sleep(1)
    ARRET.set()


def main():
    global PORT
    url_file = None
    if "--url-file" in sys.argv:
        url_file = sys.argv[sys.argv.index("--url-file") + 1]
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Gestion)
    PORT = srv.server_address[1]
    url = "http://127.0.0.1:%d/?k=%s" % (PORT, TOKEN)
    for sig in (signal.SIGHUP, signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, signal_recu)
    threading.Thread(target=surveiller_arret, args=(srv,), daemon=True).start()
    reprendre_tests()
    threading.Thread(target=lancer_scan, daemon=True).start()
    cpu_usage()
    if url_file:
        try:
            # Sans O_CREAT : Ubuntu interdit à root de « créer » par-dessus un fichier d'un
            # utilisateur dans /tmp (fs.protected_regular), et l'appli ne démarrait pas.
            fd = os.open(url_file, os.O_WRONLY | os.O_TRUNC)
            with os.fdopen(fd, "w") as f:
                f.write(url)
        except Exception:
            log_erreur("fichier d'adresse")
    if "--lanceur" in sys.argv:
        pid = to_int(sys.argv[sys.argv.index("--lanceur") + 1])
        if pid:
            threading.Thread(target=surveiller_lanceur, args=(pid, srv), daemon=True).start()
    try:
        print("Diagnostic PC (Linux) en marche : " + url, flush=True)
    except OSError:
        pass
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    try:
        print("Diagnostic arrêté.", flush=True)
    except OSError:
        pass   # le terminal est déjà fermé


if __name__ == "__main__":
    main()
