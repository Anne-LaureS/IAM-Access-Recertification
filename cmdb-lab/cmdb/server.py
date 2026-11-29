"""CMDB de lab : catalogue des applications (propriétaire, suppléant, critères de criticité
déclarés par le métier), avec une interface web et une API HTTP.

  GET /                               interface web : catalogue, recherche, fiche modifiable
  GET /api/health                     état du service
  GET /api/applications               toutes les applications
  GET /api/applications/<nom>         une application
  PUT /api/applications/<nom>         modifie une application (propriétaire, suppléant,
                                      critères, description, statut)
  GET /api/access-committee           comité des accès (destinataire des escalades)

Le fichier de données est relu à chaque requête et réécrit à chaque modification, avec la date
du jour : Sync-FromCmdb.ps1 en déduit les écarts avec les fichiers du dépôt. Pas
d'authentification : le service n'écoute que sur la machine locale (docker-compose.yml).
Bibliothèque standard Python uniquement.
"""
import datetime
import json
import os
import re
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

DATA_FILE = os.environ.get("CMDB_DATA", "/data/cmdb-data.json")
STATIC_DIR = os.environ.get("CMDB_STATIC", "/app/static")
PORT = int(os.environ.get("CMDB_PORT", "8090"))
WRITE_LOCK = threading.Lock()
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
LOGIN = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
STATUSES = ("En production", "En projet", "En retrait")


def load():
    with open(DATA_FILE, encoding="utf-8") as f:
        return json.load(f)


def save(data):
    # Écriture en place : le fichier est monté seul dans le conteneur, un renommage échouerait.
    # Le JSON est construit entièrement avant d'ouvrir le fichier.
    text = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    with open(DATA_FILE, "w", encoding="utf-8") as f:
        f.write(text)


def check_person(p, label):
    """Renvoie la personne nettoyée, ou lève ValueError avec un message lisible."""
    if not isinstance(p, dict):
        raise ValueError(f"{label} : objet attendu")
    name = str(p.get("Name", "")).strip()
    login = str(p.get("Login", "")).strip()
    email = str(p.get("Email", "")).strip()
    if not name or len(name) > 100:
        raise ValueError(f"{label} : nom obligatoire (100 caractères au plus)")
    if not LOGIN.match(login):
        raise ValueError(f"{label} : login invalide")
    if not EMAIL.match(email):
        raise ValueError(f"{label} : adresse invalide")
    return {"Name": name, "Login": login, "Email": email}


def apply_update(app, body):
    """Applique les champs modifiables de body à app ; lève ValueError si invalide."""
    if not isinstance(body, dict):
        raise ValueError("objet JSON attendu")
    owner = check_person(body.get("Owner", app["Owner"]), "Propriétaire")
    backup = check_person(body.get("Backup", app["Backup"]), "Suppléant")
    if owner["Login"].lower() == backup["Login"].lower():
        raise ValueError("le suppléant doit être une autre personne que le propriétaire")
    crit = body.get("BusinessCriteria", app["BusinessCriteria"])
    if not isinstance(crit, dict):
        raise ValueError("BusinessCriteria : objet attendu")
    fin, sens = crit.get("FinancialImpact"), crit.get("SensitiveData")
    if not isinstance(fin, bool) or not isinstance(sens, bool):
        raise ValueError("FinancialImpact et SensitiveData : vrai ou faux")
    reg = str(crit.get("Regulatory", "")).strip()[:40]
    desc = str(body.get("Description", app.get("Description", ""))).strip()[:200]
    status = body.get("Status", app.get("Status", STATUSES[0]))
    if status not in STATUSES:
        raise ValueError(f"Status : {', '.join(STATUSES)}")
    app.update({"Description": desc, "Status": status,
                "BusinessCriteria": {"FinancialImpact": fin, "Regulatory": reg, "SensitiveData": sens},
                "Owner": owner, "Backup": backup})


class Handler(BaseHTTPRequestHandler):
    server_version = "cmdb-lab/1.1"

    def send_json(self, status, body):
        payload = json.dumps(body, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def send_static(self, name, ctype):
        try:
            with open(os.path.join(STATIC_DIR, name), "rb") as f:
                payload = f.read()
        except OSError:
            self.send_json(404, {"error": "interface absente"})
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        path = unquote(urlparse(self.path).path).rstrip("/")
        if path in ("", "/index.html"):
            self.send_static("index.html", "text/html; charset=utf-8")
            return
        try:
            data = load()
        except (OSError, ValueError) as exc:
            self.send_json(500, {"error": f"catalogue illisible : {exc}"})
            return
        apps = data.get("Applications", [])
        if path == "/api/health":
            self.send_json(200, {"status": "ok", "applications": len(apps), "updated": data.get("Updated")})
        elif path == "/api/applications":
            self.send_json(200, apps)
        elif path.startswith("/api/applications/"):
            name = path[len("/api/applications/"):]
            match = next((a for a in apps if a["Name"].lower() == name.lower()), None)
            if match:
                self.send_json(200, match)
            else:
                self.send_json(404, {"error": f"application inconnue : {name}"})
        elif path == "/api/access-committee":
            self.send_json(200, data.get("AccessCommittee", {}))
        else:
            self.send_json(404, {"error": "ressource inconnue", "endpoints": [
                "/", "/api/health", "/api/applications", "/api/applications/<nom>", "/api/access-committee"]})

    def do_PUT(self):
        path = unquote(urlparse(self.path).path).rstrip("/")
        if not path.startswith("/api/applications/"):
            self.send_json(405, {"error": "seule une application se modifie : PUT /api/applications/<nom>"})
            return
        name = path[len("/api/applications/"):]
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 20000:
                raise ValueError("corps JSON attendu (20 Ko au plus)")
            body = json.loads(self.rfile.read(length).decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as exc:
            self.send_json(400, {"error": f"requête invalide : {exc}"})
            return
        with WRITE_LOCK:
            data = load()
            app = next((a for a in data.get("Applications", []) if a["Name"].lower() == name.lower()), None)
            if not app:
                self.send_json(404, {"error": f"application inconnue : {name}"})
                return
            try:
                apply_update(app, body)
            except ValueError as exc:
                self.send_json(400, {"error": str(exc)})
                return
            data["Updated"] = datetime.date.today().isoformat()
            try:
                save(data)
            except OSError as exc:
                self.send_json(500, {"error": f"catalogue non enregistré (fichier en lecture seule ?) : {exc}"})
                return
        self.send_json(200, app)

    def do_POST(self):
        self.send_json(405, {"error": "création et suppression non prises en charge : modifier une application (PUT)"})

    do_PATCH = do_DELETE = do_POST

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} {fmt % args}", flush=True)


if __name__ == "__main__":
    print(f"CMDB de lab sur le port {PORT}, catalogue {DATA_FILE}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
