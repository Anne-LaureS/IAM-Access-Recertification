"""CMDB de lab : un service HTTP minimal, en lecture seule, qui publie le catalogue des
applications (propriétaire, suppléant, critères de criticité déclarés par le métier).

Le fichier de données est relu à chaque requête : une modification du catalogue est visible
immédiatement, sans redémarrage. Bibliothèque standard Python uniquement.

  GET /api/health                     état du service
  GET /api/applications               toutes les applications
  GET /api/applications/<nom>         une application
  GET /api/access-committee           comité des accès (destinataire des escalades)
"""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

DATA_FILE = os.environ.get("CMDB_DATA", "/data/cmdb-data.json")
PORT = int(os.environ.get("CMDB_PORT", "8090"))


def load():
    with open(DATA_FILE, encoding="utf-8") as f:
        return json.load(f)


class Handler(BaseHTTPRequestHandler):
    server_version = "cmdb-lab/1.0"

    def send_json(self, status, body):
        payload = json.dumps(body, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        path = unquote(urlparse(self.path).path).rstrip("/")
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
                "/api/health", "/api/applications", "/api/applications/<nom>", "/api/access-committee"]})

    def do_POST(self):
        self.send_json(405, {"error": "CMDB en lecture seule : modifier le catalogue (cmdb-data.json)"})

    do_PUT = do_PATCH = do_DELETE = do_POST

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} {fmt % args}", flush=True)


if __name__ == "__main__":
    print(f"CMDB de lab sur le port {PORT}, catalogue {DATA_FILE}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
