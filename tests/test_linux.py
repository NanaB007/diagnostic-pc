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
