# CMDB de lab et boîte mail de test

Deux services Docker, exposés uniquement sur la machine locale (`127.0.0.1`) :

| Service | Rôle | Adresse |
|---|---|---|
| `cmdb` | catalogue des applications : propriétaire, suppléant (nom, login, adresse), critères de criticité déclarés par le métier. API HTTP en lecture seule | http://localhost:8090/api/applications |
| `mailhog` | serveur SMTP de test : reçoit les relances de recertification et les affiche dans une boîte web, sans jamais les remettre | http://localhost:8025 (SMTP : `localhost:1025`) |

Les données sont **fictives** (personnes du lab AD).

## Démarrage

```bash
cd cmdb-lab
docker compose up -d
curl http://localhost:8090/api/health
```

## API de la CMDB

| Requête | Réponse |
|---|---|
| `GET /api/health` | état, nombre d'applications, date du catalogue |
| `GET /api/applications` | toutes les applications |
| `GET /api/applications/<nom>` | une application (404 si inconnue) |
| `GET /api/access-committee` | comité des accès, destinataire des escalades |
| `POST`, `PUT`, `PATCH`, `DELETE` | 405 : lecture seule |

Le service ([`cmdb/server.py`](cmdb/server.py)) n'utilise que la bibliothèque standard Python. Il relit
[`cmdb-data.json`](cmdb-data.json) à chaque requête : une modification du catalogue est servie
immédiatement. La fiche de Paiements-SEPA, ouverte dans le navigateur (`http://localhost:8090/api/applications/Paiements-SEPA`) :

![Fiche Paiements-SEPA servie par la CMDB](../screenshots/cmdb-fiche-paiements-sepa.png)

Le même contenu, en texte :

```json
{
  "Name": "Paiements-SEPA",
  "Description": "Émission et validation des virements",
  "Status": "En production",
  "BusinessCriteria": { "FinancialImpact": true, "Regulatory": "", "SensitiveData": false },
  "Owner":  { "Name": "Marion Riviere", "Login": "mriviere", "Email": "mriviere@society.local" },
  "Backup": { "Name": "Jules Barre", "Login": "jbarre", "Email": "jbarre@society.local" }
}
```

## Branchement sur la recertification

La CMDB est la **source de vérité** des applications. [`Sync-FromCmdb.ps1`](../Sync-FromCmdb.ps1)
l'interroge, signale les écarts avec les fichiers du dépôt, puis régénère `app-criteria.json`
(critères de criticité) et `app-owners.json` (propriétaires, suppléants, adresses). Ces deux fichiers
restent des copies versionnées : une campagne se rejoue sans la CMDB, et l'historique git montre ce
qui a changé dans le catalogue.

Exemple : le propriétaire de Marketing change dans la CMDB, et une donnée sensible est déclarée.

```
CMDB http://localhost:8090 : 21 applications (catalogue mis à jour le 2026-11-29)
  ~ Marketing : SensitiveData False -> True (relancer Update-AppCriticality.ps1)
  ~ Marketing : propriétaire ymichel -> tgirard
  ~ Marketing : suppléant tgirard -> ymichel
Critères modifiés : relancer Update-AppCriticality.ps1 pour recalculer app-criticality.json.
```

Les relances partent ensuite vers les bonnes personnes :

```powershell
.\Sync-FromCmdb.ps1
.\New-ReviewReminders.ps1 -CampaignCsv .\campagne-2\CertificationCampaign.csv -Deadline 2026-12-28 `
    -AppOwnersJson .\app-owners.json -OutputFolder .\campagne-2\relances -Send
```

![Les 39 relances de lancement reçues dans MailHog](../screenshots/mailhog-relances-lancement.png)

## Limites

- Lecture seule : le catalogue se modifie dans `cmdb-data.json`. Une vraie CMDB a ses propres
  écrans, droits et historique.
- Pas d'authentification sur l'API : acceptable parce qu'elle n'écoute que sur `127.0.0.1`.
- MailHog garde les messages en mémoire : ils disparaissent à l'arrêt du conteneur.
