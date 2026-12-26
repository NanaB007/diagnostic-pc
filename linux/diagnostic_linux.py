#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Diagnostic PC - version Linux (Ubuntu, Wubuntu, Mint, Debian...)
Petit serveur local (127.0.0.1 uniquement) + interface dans le navigateur.
Aucune dependance : seulement Python 3 et les outils deja presents sur le systeme.
Lance-le avec LANCER-DIAGNOSTIC.sh (droits administrateur = plus d'informations).
"""
import glob
import json
import os
import re
import secrets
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

VERSION = "1.1"
BASE = os.path.dirname(os.path.abspath(__file__))
RAPPORTS = os.path.join(BASE, "Rapports")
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


def masquer_prive(texte, secrets_connus):
    """Remplace dans un texte les infos qui identifient le PC (nom, adresses, Wi-Fi)."""
    for mot in secrets_connus:
        if mot and len(mot) >= 3:
            texte = re.sub(r"(?<![A-Za-z0-9])%s(?![A-Za-z0-9])" % re.escape(mot), "[masqué]", texte)
    texte = re.sub(r"\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b", "[masqué]", texte)
    return re.sub(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", "[masqué]", texte)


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
    if rows:
        s["tables"].append({"titre": "Barrettes installées",
                            "cols": ["Emplacement", "Taille", "Type", "Vitesse", "Marque", "Référence"],
                            "rows": rows})
        s["kv"].append(["Emplacements libres", str(vides)])
    elif not IS_ROOT:
        s["notes"].append("Lance l'appli avec le mot de passe administrateur pour voir les barrettes (marque, vitesse).")
    return s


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
            ecr.append([os.path.basename(c).split("-", 1)[1], modes[0] if modes else "-"])
    if ecr:
        s["tables"].append({"titre": "Écrans branchés", "cols": ["Sortie", "Résolution max"], "rows": ecr})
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


def s_stockage():
    s = section("stockage", "Stockage (disques)")
    RAW["smart"] = []
    RAW["smart_alertes"] = []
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
                alertes = alertes_smart(sm)
                if alertes:
                    RAW["smart_alertes"].append((nom, alertes))
                    if etat == "OK":
                        etat = "À surveiller : " + ", ".join(alertes)
            except Exception:
                log_erreur("smartctl " + nom)
        rows.append([nom, (d.get("model") or "-").strip(), taille(d.get("size")), genre, etat, temp, heures, usure])
    s["tables"].append({"titre": "Disques", "cols": ["Nom", "Modèle", "Taille", "Type", "Santé SMART",
                                                     "Température", "Heures d'utilisation", "Usure"], "rows": rows})
    if not IS_ROOT:
        s["notes"].append("La santé des disques (SMART) demande le mot de passe administrateur.")
    elif not have("smartctl"):
        s["notes"].append("Pour la santé des disques, installe smartmontools : sudo apt install smartmontools")
    parts = []
    RAW["racine_libre"] = None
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


def s_peripheriques():
    s = section("peripheriques", "Périphériques et pilotes")
    rows, sans = [], []
    for d in pci_devices():
        rows.append([d["classe"], d["nom"], d["pilote"] or "AUCUN"])
        if not d["pilote"] and not any(x in d["classe"] for x in ("Host bridge", "ISA bridge", "PCI bridge",
                                                                  "Signal processing", "RAM memory", "Memory controller",
                                                                  "Non-Essential", "Performance counters",
                                                                  "SMBus", "System peripheral")):
            sans.append([d["classe"], d["nom"], d["modules"] or "-"])
    RAW["sans_pilote"] = sans if rows else None   # None : lspci absent, on ne sait pas
    if sans:
        s["tables"].append({"titre": "⚠ Appareils SANS pilote", "cols": ["Type", "Appareil", "Pilotes possibles"],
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
    if IS_ROOT and have("ufw"):
        o = run(["ufw", "status"])
        fw = "Activé" if "Status: active" in o else ("Désactivé" if o else "-")
    RAW["parefeu"] = fw
    maj = None
    if have("apt"):
        o = run(["apt", "list", "--upgradable"], timeout=40)
        maj = sum(1 for line in o.splitlines() if "upgradable from" in line)
    RAW["maj"] = maj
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

ETAT_SCAN = {"pret": False, "etape": "", "sections": [], "date": ""}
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
    with VERROU:
        ETAT_SCAN.update({"pret": True, "etape": "", "sections": res,
                          "date": datetime.now().strftime("%d/%m/%Y %H:%M")})


# --------------------------------------------------------------------------
# Capteurs en direct
# --------------------------------------------------------------------------
_PREV_STAT = None
_NV_CACHE = {"t": 0, "temp": None}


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
    cpu_t = choisir_temp(temps, ["coretemp", "k10temp", "zenpower", "cpu_thermal", "x86_pkg_temp",
                                 "acpitz", "thinkpad"])
    gpu_t = choisir_temp(temps, ["amdgpu", "radeon", "nouveau"])
    if gpu_t is None and have("nvidia-smi"):
        if time.time() - _NV_CACHE["t"] > 3:
            o = run(["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"], timeout=4)
            _NV_CACHE.update({"t": time.time(), "temp": to_int(o.splitlines()[0]) if o.strip() else None})
        gpu_t = _NV_CACHE["temp"]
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
        "cpu_temp": cpu_t, "gpu_temp": gpu_t,
        "cpu_usage": cpu_usage(),
        "freq_mhz": round(sum(freqs) / len(freqs) / 1000) if freqs else None,
        "ram_pct": round(100.0 * (tot - av) / tot, 1) if tot else None,
        "ram_txt": "%s / %s" % (taille(tot - av), taille(tot)) if tot else "-",
        "temps": temps, "fans": fans, "batterie": bat,
    }


# --------------------------------------------------------------------------
# Checklist
# --------------------------------------------------------------------------


def checklist():
    L = lire_live()
    items = []

    def add(label, etat, detail):
        items.append({"label": label, "etat": etat, "detail": detail})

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
        return {"items": items}
    sm = RAW.get("smart", [])
    if sm:
        mauvais = [n for n, ok in sm if not ok]
        faibles = RAW.get("smart_alertes", [])
        if mauvais:
            add("Santé des disques (SMART)", "bad", "Problème sur %s : sauvegarde tes fichiers !" % ", ".join(mauvais))
        elif faibles:
            add("Santé des disques (SMART)", "warn", " ; ".join("%s : %s" % (n, ", ".join(a)) for n, a in faibles))
        else:
            add("Santé des disques (SMART)", "ok", "Tous les disques sont OK")
    else:
        add("Santé des disques (SMART)", "info", "Non lue (droits admin ou smartmontools manquants)")
    rl = RAW.get("racine_libre")
    if rl is not None:
        add("Espace libre sur le disque système", "ok" if rl >= 15 else ("warn" if rl >= 5 else "bad"),
            "%d %% libre" % rl)
    for b in RAW.get("batteries", []):
        if b["sante"] is not None:
            add("Santé de la batterie", "ok" if b["sante"] >= 70 else ("warn" if b["sante"] >= 40 else "bad"),
                "%d %% de la capacité d'origine" % b["sante"])
    sp = RAW.get("sans_pilote")
    if sp is None:
        add("Pilotes", "info", "Impossible à vérifier (outil lspci absent)")
    else:
        add("Pilotes", "warn" if sp else "ok",
            ("%d appareil(s) sans pilote" % len(sp)) if sp else "Tous les appareils ont un pilote")
    en = RAW.get("erreurs_noyau")
    if en is None:
        add("Erreurs du noyau depuis le démarrage", "info", "Non lues (droits administrateur nécessaires)")
    else:
        add("Erreurs du noyau depuis le démarrage", "ok" if en == 0 else ("warn" if en < 30 else "bad"), str(en))
    se = RAW.get("services_echec")
    if se is not None:
        add("Services du système", "warn" if se else "ok", ("En échec : " + ", ".join(se)) if se else "Tous OK")
    mj = RAW.get("maj")
    if mj is not None:
        add("Mises à jour", "ok" if mj == 0 else "warn", "À jour" if mj == 0 else "%d en attente" % mj)
    pf = RAW.get("parefeu")
    if pf in ("Activé", "Désactivé"):
        add("Pare-feu", "ok" if pf == "Activé" else "warn", pf)
    if not IS_ROOT:
        add("Droits administrateur", "info", "Lancé sans mot de passe : certaines vérifications manquent")
    return {"items": items}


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
        try:
            p = subprocess.Popen(["ubuntu-drivers", "install"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                 text=True, env=dict(ENV_C, DEBIAN_FRONTEND="noninteractive"), errors="replace")
            for line in p.stdout:
                JOB["sortie"] = (JOB["sortie"] + line)[-20000:]
            JOB["code"] = p.wait()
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


def svg_courbe(hist):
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
            '<p class="leg"><b style="color:#111">━ Température CPU (°C)</b> &nbsp; '
            '<b style="color:#888">┅ Utilisation CPU (%%)</b> &nbsp; <b style="color:#2563eb">━ Ventilateur '
            '(tr/min)</b></p>') % (W, Hh, lignes)


EXPORTS = {}      # nom du rapport -> chemin réel (seuls ces fichiers peuvent être rouverts)


PRIVES = ("Nom du PC", "Wi-Fi connecté", "DNS", "Box / passerelle")


def infos_privees():
    """Nom du PC et de l'utilisateur, nom du Wi-Fi : à cacher dans un rapport partagé."""
    mots = [socket.gethostname(), os.environ.get("SUDO_USER") or os.environ.get("USER")]
    for s in ETAT_SCAN["sections"]:
        mots += [str(v) for k, v in s["kv"] if k == "Wi-Fi connecté"]
    return [m for m in mots if m and m not in ("root", "localhost", "(caché)")]


def exporter(hist, masquer=False):
    nom = "Diagnostic-Linux_%s_%s.html" % (
        "partage" if masquer else (re.sub(r"[^A-Za-z0-9_-]", "", socket.gethostname()) or "PC"),
        datetime.now().strftime("%Y-%m-%d_%H-%M-%S"))
    e = H.escape
    corps = "<h1>Diagnostic PC (Linux)</h1><p>Rapport du %s</p>" % e(datetime.now().strftime("%d/%m/%Y à %H:%M"))
    corps += "<h2>Checklist</h2><table>"
    sym = {"ok": "✔", "warn": "!", "bad": "✖", "info": "i"}
    for it in checklist()["items"]:
        corps += '<tr class="%s"><td>%s</td><td>%s</td><td>%s</td></tr>' % (
            it["etat"], sym[it["etat"]], e(it["label"]), e(it["detail"]))
    corps += "</table>"
    if hist:
        corps += "<h2>Courbe (dernières mesures)</h2>" + svg_courbe(hist)
    L = lire_live()
    corps += "<h2>Capteurs au moment du rapport</h2><table>"
    for t in L["temps"]:
        corps += "<tr><td>%s</td><td>%s</td><td>%s °C</td></tr>" % (e(t["capteur"]), e(t["label"]), t["c"])
    for f in L["fans"]:
        corps += "<tr><td>Ventilateur</td><td>%s</td><td>%s tr/min</td></tr>" % (e(f["nom"]), f["rpm"])
    if not L["fans"]:
        corps += "<tr><td>Ventilateur</td><td colspan=2>Vitesse non transmise par le PC</td></tr>"
    corps += "</table>"
    for s in ETAT_SCAN["sections"]:
        corps += "<h2>%s</h2>" % e(s["titre"])
        if s["kv"]:
            corps += "<table>" + "".join("<tr><th>%s</th><td>%s</td></tr>" % (e(k), "[masqué]" if masquer and k in PRIVES else e(str(v))) for k, v in s["kv"]) \
                     + "</table>"
        for t in s["tables"]:
            corps += "<h3>%s</h3><table><tr>%s</tr>" % (e(t["titre"]), "".join("<th>%s</th>" % e(c) for c in t["cols"]))
            corps += "".join("<tr>%s</tr>" % "".join("<td>%s</td>" % e(str(c)) for c in r) for r in t["rows"])
            corps += "</table>"
        for n in s["notes"]:
            corps += '<p class="note">%s</p>' % e(n)
    if masquer:
        corps = masquer_prive(corps, [e(m) for m in infos_privees()])
    page = ("<!DOCTYPE html><html lang='fr'><head><meta charset='utf-8'><title>Diagnostic Linux</title><style>"
            "body{font:15px/1.5 system-ui,sans-serif;max-width:1000px;margin:30px auto;padding:0 16px;color:#111}"
            "h1{margin-bottom:0}h2{margin-top:32px;border-bottom:2px solid #111;padding-bottom:4px}"
            "table{border-collapse:collapse;width:100%;margin:8px 0}td,th{border:1px solid #ddd;padding:6px 8px;"
            "text-align:left;vertical-align:top}th{background:#f4f4f5;width:30%}.note{color:#666}"
            "tr.ok td:first-child{color:#16a34a;font-weight:bold}tr.warn td:first-child{color:#ca8a04;font-weight:bold}"
            "tr.bad td:first-child{color:#dc2626;font-weight:bold}tr.info td:first-child{color:#2563eb}"
            ".leg{font-size:13px}</style></head><body>@@CORPS@@</body></html>").replace("@@CORPS@@", corps)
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
    try:
        os.chmod(chemin, 0o644)
        if IS_ROOT and os.environ.get("SUDO_UID"):   # le rapport appartient à l'utilisateur, pas à root
            os.chown(chemin, int(os.environ["SUDO_UID"]), int(os.environ.get("SUDO_GID", "-1")))
    except Exception:
        pass
    EXPORTS[nom] = chemin
    return {"ok": True, "fichier": nom, "chemin": chemin}


# --------------------------------------------------------------------------
# Serveur web local
# --------------------------------------------------------------------------
with open(os.path.join(BASE, "interface.html"), encoding="utf-8") as _f:
    PAGE = _f.read()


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
            if p == "/api/export":
                data = data if isinstance(data, dict) else {}
                hist = data.get("historique")
                return self.envoyer(200, exporter(hist if isinstance(hist, list) else [],
                                                  masquer=data.get("masquer") is True))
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


def surveiller_lanceur(pid, srv):
    """Arrête l'appli quand la fenêtre du terminal est fermée (sinon elle resterait ouverte en administrateur)."""
    while os.path.exists("/proc/%d" % pid) or JOB["en_cours"]:
        time.sleep(1)
    srv.shutdown()


def main():
    global PORT
    url_file = None
    if "--url-file" in sys.argv:
        url_file = sys.argv[sys.argv.index("--url-file") + 1]
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Gestion)
    PORT = srv.server_address[1]
    url = "http://127.0.0.1:%d/?k=%s" % (PORT, TOKEN)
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
    print("Diagnostic PC (Linux) en marche : " + url, flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    print("Diagnostic arrêté.", flush=True)


if __name__ == "__main__":
    main()
