"""Tests de la version Linux : python3 -m unittest discover -s tests"""
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request

LINUX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "linux")
sys.path.insert(0, LINUX)
import diagnostic_linux as d  # noqa: E402


class Fonctions(unittest.TestCase):
    def test_smart_signale_les_secteurs(self):
        sm = {"ata_smart_attributes": {"table": [{"id": 5, "raw": {"value": 8}}, {"id": 9, "raw": {"value": 900}}]}}
        self.assertEqual(d.alertes_smart(sm), ["8 secteurs réalloués"])
        self.assertEqual(d.alertes_smart({}), [])

    def test_smart_nvme(self):
        r = d.alertes_smart({"nvme_smart_health_information_log": {"percentage_used": 95, "media_errors": 2}})
        self.assertEqual(len(r), 2)

    def test_masquage(self):
        r = d.masquer_prive("PC monpc, ip 192.168.1.20/24, mac aa:bb:cc:dd:ee:ff, compteur 12", ["monpc"])
        for prive in ("monpc", "192.168.1.20", "aa:bb:cc:dd:ee:ff"):
            self.assertNotIn(prive, r)
        self.assertIn("compteur 12", r)

    def test_anglais(self):
        T = d.Traducteur("en")
        self.assertEqual(T("À surveiller"), "Keep an eye on it")
        self.assertEqual(T("⚠ 12,5 Go"), "⚠ 12.5 GB")
        self.assertEqual(T("Très bon (54 °C au maximum)"), "Very good (54 °C at most)")
        self.assertEqual(T("mot inconnu"), "mot inconnu")
        self.assertEqual(d.Traducteur("fr")("À surveiller"), "À surveiller")
        manquants = [c for c in d.CONSEILS.values() if T(c) == c]
        self.assertEqual(manquants, [])

    def test_disque(self):
        with tempfile.TemporaryDirectory(dir=os.path.expanduser("~")) as t:
            m = d.mesurer_disque(t, mo=32, petits=0.3)
            self.assertEqual(os.listdir(t), [])
        self.assertTrue(all(m[k] > 0 for k in ("lecture", "ecriture", "petits")), m)
        self.assertEqual(d.juger_disque(40)["etat"], "warn")

    def _gpu(self, temps, charge=99, page=True, duree=1):
        anciens = d.lire_live, d.charge_gpu
        suite, dernier = iter(temps), [None]

        def faux():
            dernier[0] = next(suite, dernier[0])
            return {"gpu_temp": dernier[0]}
        d.lire_live, d.charge_gpu = faux, lambda: charge
        try:
            r = d.lancer_test_gpu(duree, 0.1, 0.5)
            for _ in range(60):
                if not d.TEST_GPU["en_cours"]:
                    break
                if page:
                    d.etat_gpu(False, "fr")
                time.sleep(0.05)
            return r, dict(d.TEST_GPU)
        finally:
            d.lire_live, d.charge_gpu = anciens
            d.TEST_GPU["resultat"] = None

    def test_carte_graphique(self):
        self.assertFalse(self._gpu([None])[0]["ok"])
        self.assertEqual(self._gpu([50, 70])[1]["resultat"]["etat"], "ok")
        self.assertIn("non valable", self._gpu([50, 51], charge=3)[1]["resultat"]["detail"])
        self.assertEqual(self._gpu([50, 90], duree=30)[1]["resultat"]["etat"], "bad")
        self.assertIn("pas ouverte", self._gpu([50], page=False)[1]["message"])

    def test_courbe_accepte_n_importe_quoi(self):
        self.assertEqual(d.svg_courbe(["x", None, 3]), "")
        self.assertIn("<svg", d.svg_courbe([{"cpu_temp": 40, "fan": "x"}, {"cpu_temp": 50, "fan": None}]))

    def _ventilos(self, rpms):
        d._LIVE.update(t=time.monotonic(), data={"cpu_temp": 70, "gpu_temp": None, "ram_pct": 10,
                       "fans": [{"nom": "f%d" % i, "rpm": r} for i, r in enumerate(rpms)]})
        return [i for i in d.checklist()["items"] if i["label"] == "Vitesse des ventilateurs"][0]["etat"]

    def test_prise_vide_pas_d_alerte(self):
        self.assertEqual(self._ventilos([0, 1200]), "ok")
        self.assertEqual(self._ventilos([0, 0]), "warn")


    def test_conseil_pour_chaque_controle(self):
        with open(d.__file__, encoding="utf-8") as f:
            code = f.read().split("def controles():")[1].split("# Test de refroidissement")[0]
        labels = set(d.re.findall(r'add\("([^"]+)"', code)) - {"Analyse complète", "Droits administrateur"}
        self.assertEqual(labels - set(d.CONSEILS), set())
        self.assertEqual(labels - set(d.EXPLICATIONS), set())
        self.assertEqual(labels - set(d.PAGES), set())

    def test_ram_bridee(self):
        self.assertEqual(d.vitesse_annoncee("DDR5", "6400 Series"), 6400)
        self.assertEqual(d.vitesse_annoncee("DDR4", "KF432C16BB/8"), 3200)
        self.assertIsNone(d.vitesse_annoncee("DDR4", "M471A1K43DB1-CWE"))
        bloc = ("Memory Device\n\tSize: 16 GB\n\tLocator: DIMM 1\n\tType: DDR5\n\tPart Number: 6400 Series\n"
                "\tConfigured Memory Speed: 4800 MT/s\n")
        anciens = d.run, d.IS_ROOT, d.RAW.get("portable"), d.RAW.get("astuces")
        d.run, d.IS_ROOT, d.RAW["astuces"] = lambda *a, **k: bloc, True, []
        try:
            d.RAW["portable"] = False
            d.s_ram()
            self.assertEqual([a["reglage"] for a in d.RAW["astuces"]], ["RAM à 4800 MT/s au lieu de 6400"])
            d.RAW["astuces"] = []
            d.RAW["portable"] = True
            d.s_ram()
            self.assertEqual(d.RAW["astuces"], [])
        finally:
            d.run, d.IS_ROOT = anciens[:2]
            d.RAW["portable"] = anciens[2]
            d.RAW["astuces"] = anciens[3] or []

    def test_ecran(self):
        b = bytearray(128)
        b[54:72] = b"\0\0\0\xfc\0GB3272QSU\n   "[:18].ljust(18)
        b[72:90] = bytes([0, 0, 0, 0xFD, 0, 48, 180]) + bytes(11)
        self.assertEqual(d.lire_edid(bytes(b)), ("GB3272QSU", 180))
        self.assertEqual(d.lire_edid(b""), ("", None))

    def test_windows_a_cote(self):
        j = {"blockdevices": [{"name": "nvme0n1", "size": 10 ** 12, "children": [
            {"name": "nvme0n1p3", "fstype": "ntfs", "size": 480 * 10 ** 9}, {"name": "nvme0n1p4", "fstype": "ntfs", "size": 10 ** 9},
            {"name": "nvme0n1p5", "fstype": "ext4", "size": 480 * 10 ** 9}]}]}
        self.assertEqual(d.autres_systemes(d.json.dumps(j)), [("nvme0n1p3", 480 * 10 ** 9)])
        self.assertEqual(d.autres_systemes("pas du json"), [])

    def test_resultats_gardes(self):
        ancien = d.RAPPORTS, d.TEST_FROID["resultat"]
        with tempfile.TemporaryDirectory() as t:
            try:
                d.RAPPORTS, d.TEST_FROID["resultat"] = t, {"etat": "ok", "detail": "Très bon (72 °C au maximum)"}
                d.garder_test("Test de refroidissement")
                d.TEST_FROID["resultat"] = None
                d.reprendre_tests()
                self.assertEqual(d.TEST_FROID["resultat"]["etat"], "ok")
                with open(d.f_tests(), encoding="utf-8") as f:
                    vieux = d.re.sub(r"\d\d/\d\d/\d{4}", "01/01/2020", f.read())
                with open(d.f_tests(), "w", encoding="utf-8") as f:
                    f.write(vieux)
                d.TEST_FROID["resultat"] = None
                d.reprendre_tests()
                self.assertIsNone(d.TEST_FROID["resultat"])
            finally:
                d.RAPPORTS, d.TEST_FROID["resultat"] = ancien
                d.DATES_TESTS.clear()

    def setUp(self):
        self._pret = d.ETAT_SCAN["pret"]
        d.ETAT_SCAN["pret"] = True

    def tearDown(self):
        d.ETAT_SCAN["pret"] = self._pret

    def test_verdict_honnete(self):
        self.assertEqual(d.verdict([{"etat": "ok"}, {"etat": "info", "nv": True}])["titre"], "Analyse incomplète")
        d.ETAT_SCAN["pret"] = False
        self.assertEqual(d.verdict([{"etat": "ok"}])["titre"], "Analyse en cours")

    def test_temperature_processeur(self):
        t = lambda c, l, v: {"capteur": c, "label": l, "c": v}
        self.assertEqual(d.temp_cpu([t("coretemp", "Core 0", 71), t("coretemp", "Package id 0", 100)]), (100, True))
        self.assertEqual(d.temp_cpu([t("k10temp", "Tctl", 90), t("k10temp", "Tdie", 63)]), (63, True))
        self.assertEqual(d.temp_cpu([t("acpitz", "temp1", 27.8)]), (27.8, False))

    def test_temperature_graphique(self):
        t = lambda l, v: {"capteur": "amdgpu", "label": l, "c": v}
        ancien, d.nvidia = d.nvidia, lambda: [96]
        try:
            self.assertEqual(d.temp_gpu([t("edge", 48)]), (96, None))
            d.nvidia = lambda: []
            self.assertEqual(d.temp_gpu([t("edge", 65), t("junction", 92), t("mem", 84)]), (65, 92))
            self.assertEqual(d.temp_gpu([]), (None, None))
        finally:
            d.nvidia = ancien

    def _controle(self, label, **raw):
        anciens = dict(d.RAW), d.IS_ROOT, d.have
        d.RAW.update(raw)
        d.IS_ROOT, d.have = True, lambda x: True
        try:
            return [i for i in d.controles() if i["label"] == label]
        finally:
            d.RAW.clear()
            d.RAW.update(anciens[0])
            d.IS_ROOT, d.have = anciens[1:]

    def test_disques_non_lus(self):
        nom = "Santé des disques (SMART)"
        i = self._controle(nom, smart=[("sda", True)], smart_alertes=[], smart_non_lus=["sdb"])[0]
        self.assertTrue(i["nv"] and "sdb" in i["detail"])
        i = self._controle(nom, smart=[], smart_alertes=[("sda", ["8 secteurs réalloués"])], smart_non_lus=[])[0]
        self.assertEqual(i["etat"], "warn")
        self.assertEqual(self._controle(nom, smart=[("sda", True)], smart_alertes=[], smart_non_lus=[])[0]["etat"], "ok")

    def test_autre_dossier_plein(self):
        self.assertEqual(self._controle("Espace libre des autres dossiers", pleines=[("/home", 100)])[0]["etat"], "bad")
        self.assertEqual(self._controle("Espace libre des autres dossiers", pleines=[]), [])

    def test_vieille_liste_de_mises_a_jour(self):
        self.assertIn("Non vérifié", self._controle("Mises à jour", maj=0, maj_age=90)[0]["detail"])
        self.assertEqual(self._controle("Mises à jour", maj=0, maj_age=1)[0]["etat"], "ok")
        self.assertEqual(self._controle("Mises à jour", maj=1, maj_age=1)[0]["etat"], "info")

    def test_masquage_complet(self):
        for prive in ("fe80::1c2:3d4", "2001:db8:0:1:2:3:4:5", "enxaabbccddeeff", "/media/marie/PHOTOS MARIE", "//nas-marie/films",
                      "/home/marie/x", "AA-BB-CC-DD-EE-FF"):
            r = d.masquer_prive(prive, [])
            self.assertIn("[masqué]", r)
            self.assertFalse([m for m in ("marie", "MARIE", "fe80", "2001", "aabb", "AA-BB") if m in r], r)
        for garde in ("10:20:30", "6.8.0-45-generic", "/dev/nvme0n1p2", "std::abort", "0000:01:00.0", "/"):
            self.assertEqual(d.masquer_prive(garde, []), garde)

    def test_rapport_avec_un_nom_piege(self):
        d._LIVE["data"] = None
        ancien, d.infos_privees = d.infos_privees, lambda: ["table"]
        try:
            r = d.exporter([], masquer=True)
            with open(r["chemin"], encoding="utf-8") as f:
                self.assertIn("<table>", f.read())
            os.remove(r["chemin"])
        finally:
            d.infos_privees = ancien

    def test_verdict(self):
        self.assertEqual(d.verdict([{"etat": "ok"}, {"etat": "info"}])["etat"], "ok")
        self.assertEqual(d.verdict([{"etat": "warn"}, {"etat": "bad"}])["etat"], "bad")

    def test_evolution(self):
        r = d.comparer({"batterie": 90, "libre": 40, "usure": {"sda": 3}}, {"batterie": 85, "libre": 40, "usure": {"sda": 4}})
        self.assertEqual([(x["ecart"], x["etat"]) for x in r], [("-5 %", "warn"), ("Stable", "ok"), ("+1 %", "warn")])
        self.assertEqual(d.comparer({}, {"batterie": None}), [])

    def test_evolution_garde_un_jour(self):
        with tempfile.TemporaryDirectory() as t:
            ancien, d.RAPPORTS = d.RAPPORTS, t
            try:
                self.assertIsNone(d.suivre_evolution("2026-01-01")["depuis"])
                d.suivre_evolution("2026-01-05")
                self.assertEqual(d.suivre_evolution("2026-01-05")["depuis"], "01/01/2026")
                with open(os.path.join(t, os.listdir(t)[0])) as f:
                    self.assertEqual(len(f.readlines()), 2)
            finally:
                d.RAPPORTS = ancien

    def test_ping(self):
        m = d.lire_ping("time=10.0 ms\ntime=14.0 ms\n4 packets transmitted, 2 received, 50% packet loss")
        self.assertEqual((m["moy"], m["gigue"], m["perte"]), (12.0, 4.0, 50.0))
        self.assertEqual(d.ligne_ping("x", d.lire_ping(""), 60)["etat"], "warn")

    def _froid(self, temps, duree=3):
        ancien, suite = d.lire_live, iter(temps)
        dernier = [None]

        def faux():
            dernier[0] = next(suite, dernier[0])
            return {"cpu_temp": dernier[0]}
        d.lire_live = faux
        try:
            r = d.lancer_test_froid(duree, 0.1)
            for _ in range(100):
                if not d.TEST_FROID["en_cours"]:
                    break
                time.sleep(0.1)
            return r, dict(d.TEST_FROID)
        finally:
            d.lire_live = ancien
            d.TEST_FROID["resultat"] = None

    def test_capteur_bloque(self):
        self.assertIn("non valable", self._froid([50], 2)[1]["resultat"]["detail"])
        ancien, d.lire_live = d.lire_live, lambda: {"cpu_temp": 27.8, "cpu_sur": False}
        try:
            self.assertFalse(d.lancer_test_froid(1)["ok"])
        finally:
            d.lire_live = ancien

    def test_refroidissement(self):
        self.assertFalse(self._froid([None])[0]["ok"])
        self.assertEqual(self._froid([50, 60, 72], 1)[1]["resultat"]["detail"], "Très bon (72 °C au maximum)")
        debut = time.monotonic()
        self.assertEqual(self._froid([50, 96], 30)[1]["resultat"]["etat"], "bad")
        self.assertLess(time.monotonic() - debut, 5)
        self.assertIn("plus lue", self._froid([50, 60, None], 30)[1]["message"])


class Serveur(unittest.TestCase):
    def setUp(self):
        self.lanceur = subprocess.Popen(["sleep", "300"])
        fd, self.f = tempfile.mkstemp()
        os.close(fd)
        self.p = subprocess.Popen([sys.executable, os.path.join(LINUX, "diagnostic_linux.py"), "--url-file", self.f,
                                   "--lanceur", str(self.lanceur.pid)], stdout=subprocess.DEVNULL)
        for _ in range(100):
            with open(self.f) as fh:
                self.url = fh.read()
            if self.url:
                break
            time.sleep(0.1)
        self.base, self.k = self.url.split("/?k=")

    def tearDown(self):
        for p in (self.p, self.lanceur):
            p.kill()
            p.wait()
        os.remove(self.f)

    def api(self, chemin, corps=None):
        data = None if corps is None else json.dumps(corps).encode()
        with urllib.request.urlopen(self.base + chemin + "?k=" + self.k, data, timeout=60) as r:
            return json.load(r)

    def test_parcours_complet(self):
        for _ in range(120):
            scan = self.api("/api/scan")
            if scan["pret"]:
                break
            time.sleep(0.5)
        self.assertTrue(scan["pret"])
        self.assertEqual(len(scan["sections"]), len(d.ANALYSES))
        self.assertFalse([s["id"] for s in scan["sections"] if any("n'a pas pu" in n for n in s["notes"])])
        self.assertTrue(self.api("/api/checklist")["items"])
        self.assertIn("Processeur", self.api("/api/resume")["texte"])
        self.assertIn("lignes", self.api("/api/connexion", {}))
        avant = self.api("/api/reglages")
        self.assertEqual(self.api("/api/reglages", {"theme": "clair", "couleur": "<x>"})["theme"], "clair")
        self.assertEqual(self.api("/api/reglages", avant), avant)
        r = self.api("/api/export", {"historique": [], "masquer": True})
        try:
            with open(r["chemin"], encoding="utf-8") as fh:
                page = fh.read()
            self.assertNotIn("<td>%s</td>" % os.uname().nodename, page)
            self.assertIn("<th>Nom du PC</th><td>[masqué]</td>", page)
        finally:
            os.remove(r["chemin"])

    def test_acces_refuse_sans_cle(self):
        with self.assertRaises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(self.base + "/api/scan?k=faux")
        self.assertEqual(e.exception.code, 403)

    def test_installation_jamais_coupee(self):
        """L'appli reçoit les signaux d'un terminal fermé, puis est tuée net : l'installation va au bout."""
        with tempfile.TemporaryDirectory() as t:
            outil, fin = os.path.join(t, "ubuntu-drivers"), os.path.join(t, "fini")
            with open(outil, "w") as f:
                f.write("#!/bin/sh\necho debut\nsleep 3\necho milieu\nsleep 1\ntouch '%s'\n" % fin)
            os.chmod(outil, 0o755)
            code = ("import sys,time,signal; sys.path.insert(0,%r); import diagnostic_linux as d\n"
                    "d.IS_ROOT=True; d.ENV_C=dict(d.ENV_C, PATH=%r)\n"
                    "for s in (signal.SIGHUP, signal.SIGTERM): signal.signal(s, d.signal_recu)\n"
                    "print(d.pilotes_installer()['ok'], flush=True); time.sleep(30)" % (LINUX, t + ":" + os.environ["PATH"]))
            p = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, text=True,
                                 env=dict(os.environ, PATH=t + ":" + os.environ["PATH"]))
            self.assertEqual(p.stdout.readline().strip(), "True")
            time.sleep(0.5)
            p.send_signal(1)
            p.send_signal(15)
            time.sleep(0.5)
            self.assertIsNone(p.poll())
            p.kill()
            p.wait()
            p.stdout.close()
            for _ in range(80):
                if os.path.exists(fin):
                    break
                time.sleep(0.1)
            self.assertTrue(os.path.exists(fin))

    def test_s_arrete_avec_un_signal(self):
        self.p.terminate()
        self.assertEqual(self.p.wait(timeout=10), 0)

    def test_s_arrete_avec_le_terminal(self):
        self.lanceur.kill()
        self.lanceur.wait()
        self.assertEqual(self.p.wait(timeout=10), 0)


if __name__ == "__main__":
    unittest.main()
