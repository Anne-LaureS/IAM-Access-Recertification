# Tests de l'API de la CMDB (cmdb/server.py) : un vrai serveur HTTP, démarré sur une copie du catalogue,
# interrogé comme le font l'interface et Sync-FromCmdb.ps1. Bibliothèque standard Python uniquement.
import importlib.util
import json
import os
import shutil
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = os.path.dirname(HERE)


def load_server(data_file):
    os.environ["CMDB_DATA"] = data_file
    os.environ["CMDB_STATIC"] = os.path.join(LAB, "cmdb", "static")
    spec = importlib.util.spec_from_file_location("cmdb_server", os.path.join(LAB, "cmdb", "server.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class CmdbApi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.data = os.path.join(cls.tmp, "cmdb-data.json")
        shutil.copy(os.path.join(LAB, "cmdb-data.json"), cls.data)
        cls.server_module = load_server(cls.data)
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), cls.server_module.Handler)
        cls.base = "http://127.0.0.1:%d" % cls.httpd.server_address[1]
        cls.server_module.Handler.log_message = lambda *a: None
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def call(self, method, path, body=None):
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method,
                                     headers={"Content-Type": "application/json"} if data else {})
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                return r.status, json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read().decode("utf-8"))

    def saved(self):
        with open(self.data, encoding="utf-8") as f:
            return json.load(f)

    # --- Lecture ---
    def test_etat_compte_applications_et_outils(self):
        status, body = self.call("GET", "/api/health")
        self.assertEqual(status, 200)
        # Le catalogue du dépôt grandit avec les applications du lab : le test compte ce que le fichier contient.
        with open(os.path.join(LAB, "cmdb-data.json"), encoding="utf-8") as f:
            expected = json.load(f)
        self.assertEqual((body["applications"], body["adminTools"]), (len(expected["Applications"]), len(expected["AdminTools"])))

    def test_une_application_sans_tenir_compte_de_la_casse(self):
        status, body = self.call("GET", "/api/applications/paiements-sepa")
        self.assertEqual(status, 200)
        self.assertEqual(body["Name"], "Paiements-SEPA")
        self.assertTrue(body["BusinessCriteria"]["FinancialImpact"])

    def test_outils_avec_perimetre_administre(self):
        status, tools = self.call("GET", "/api/admin-tools")
        self.assertEqual(status, 200)
        by_name = {t["Name"]: t for t in tools}
        self.assertEqual(by_name["midPoint"]["Administers"], ["*"])
        self.assertFalse(by_name["Wazuh"]["GrantsAccess"])
        self.assertIn("Bastion", by_name["Okta"]["Administers"])

    def test_fiche_inconnue_404(self):
        self.assertEqual(self.call("GET", "/api/applications/Inconnue")[0], 404)
        self.assertEqual(self.call("GET", "/api/admin-tools/Inconnu")[0], 404)

    def test_ressource_inconnue_liste_les_points_d_entree(self):
        status, body = self.call("GET", "/api/rien")
        self.assertEqual(status, 404)
        self.assertIn("/api/admin-tools", body["endpoints"])

    def test_comite_des_acces(self):
        status, body = self.call("GET", "/api/access-committee")
        self.assertEqual(status, 200)
        self.assertTrue(body["Email"])

    # --- Modification : règles ---
    def person(self, login):
        return {"Name": login.title(), "Login": login, "Email": login + "@society.local"}

    def test_suppleant_identique_au_proprietaire_refuse(self):
        status, body = self.call("PUT", "/api/applications/CRM", {"Owner": self.person("croussel"), "Backup": self.person("CROUSSEL")})
        self.assertEqual(status, 400)
        self.assertIn("suppléant", body["error"])

    def test_adresse_invalide_refusee(self):
        bad = {"Name": "Emma Bonnet", "Login": "ebonnet", "Email": "pas-une-adresse"}
        status, body = self.call("PUT", "/api/applications/CRM", {"Backup": bad})
        self.assertEqual(status, 400)
        self.assertIn("adresse", body["error"])

    def test_critere_qui_n_est_pas_vrai_ou_faux_refuse(self):
        crit = {"FinancialImpact": "oui", "SensitiveData": True, "Regulatory": ""}
        self.assertEqual(self.call("PUT", "/api/applications/CRM", {"BusinessCriteria": crit})[0], 400)

    def test_statut_hors_liste_refuse(self):
        self.assertEqual(self.call("PUT", "/api/applications/CRM", {"Status": "Supprimé"})[0], 400)

    def test_refus_ne_modifie_pas_le_fichier(self):
        before = self.saved()
        self.call("PUT", "/api/applications/CRM", {"Status": "Supprimé"})
        self.assertEqual(self.saved(), before)

    # --- Modification : enregistrement ---
    def test_modification_enregistree_et_datee(self):
        status, body = self.call("PUT", "/api/applications/Marketing", {"Description": "Campagnes et études"})
        self.assertEqual(status, 200)
        self.assertEqual(body["Description"], "Campagnes et études")
        saved = self.saved()
        self.assertEqual(next(a for a in saved["Applications"] if a["Name"] == "Marketing")["Description"], "Campagnes et études")
        import datetime
        self.assertEqual(saved["Updated"], datetime.date.today().isoformat())

    def test_outil_modifiable_sans_toucher_a_son_perimetre(self):
        body = {"Description": "SIEM du lab", "GrantsAccess": True, "Administers": ["*"]}
        status, tool = self.call("PUT", "/api/admin-tools/Wazuh", body)
        self.assertEqual(status, 200)
        self.assertEqual(tool["Description"], "SIEM du lab")
        self.assertFalse(tool["GrantsAccess"])
        self.assertEqual(tool["Administers"], [])

    # --- Méthodes non prises en charge ---
    def test_ni_creation_ni_suppression(self):
        self.assertEqual(self.call("POST", "/api/applications", {"Name": "X"})[0], 405)
        self.assertEqual(self.call("DELETE", "/api/applications/CRM")[0], 405)
        self.assertEqual(self.call("PUT", "/api/access-committee", {"Name": "X"})[0], 405)


if __name__ == "__main__":
    unittest.main(verbosity=2)
