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
        self.assertEqual(T("⚠ 12,5 Go"), "⚠ 12,5 GB")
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

    def test_s_arrete_avec_le_terminal(self):
        self.lanceur.kill()
        self.lanceur.wait()
        self.assertEqual(self.p.wait(timeout=10), 0)


if __name__ == "__main__":
    unittest.main()
