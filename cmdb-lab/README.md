# 🗂️ CMDB de lab et boîte mail de test

![Python](https://img.shields.io/badge/Python-3.12-3776AB?style=for-the-badge&logo=python&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![MailHog](https://img.shields.io/badge/MailHog-1.0.1-8B0000?style=for-the-badge)
![CMDB](https://img.shields.io/badge/CMDB-source%20de%20v%C3%A9rit%C3%A9-0d1117?style=for-the-badge)

Deux services Docker, exposés uniquement sur la machine locale (`127.0.0.1`) :

| Service | Rôle | Adresse |
|---|---|---|
| `cmdb` | catalogue des applications et des outils d'administration des accès : propriétaire, suppléant (nom, login, adresse), critères de criticité déclarés par le métier, périmètre administré. Interface web et API HTTP | http://localhost:8090 |
| `mailhog` | serveur SMTP de test : reçoit les relances de recertification et les affiche dans une boîte web, sans jamais les remettre | http://localhost:8025 (SMTP : `localhost:1025`) |

Les données sont celles d'un **lab expérimental** (personnes du lab AD).

## 🚀 Démarrage

```bash
cd cmdb-lab
docker compose up -d
```

Puis ouvrir http://localhost:8090 dans le navigateur.

## 🖥️ Interface

Le catalogue des applications (21 à l'origine, une de plus à chaque application intégrée au lab), avec une synthèse, une recherche (application ou personne) et des
filtres par critère déclaré :

![Catalogue des applications dans l'interface de la CMDB](../screenshots/cmdb-interface-catalogue.png)

Un clic sur une ligne ouvre la fiche de l'application : description, statut, propriétaire, suppléant
et critères de criticité, modifiables. Choisir une personne déjà connue du catalogue remplit son
login et son adresse. Le service contrôle chaque modification et refuse, avec un message :

- un suppléant identique au propriétaire (il doit pouvoir revoir les accès du propriétaire) ;
- une adresse ou un login invalide ;
- un critère qui n'est pas vrai ou faux.

<img src="../screenshots/cmdb-interface-fiche-erp.png" alt="Fiche ERP dans l'interface de la CMDB" width="460">

Chaque modification réécrit [`cmdb-data.json`](cmdb-data.json) et date le catalogue du jour.

Sous le catalogue, les **outils d'administration des accès** (midPoint, bastion, coffre et JIT, Okta, Wazuh) :
propriétaire, suppléant, dépôt du portfolio, ce que l'outil administre et s'il attribue ou ouvre des accès.
Leur fiche se modifie comme celle d'une application ; le périmètre administré, lui, se change dans le fichier
de données.

![Outils d'administration des accès dans l'interface de la CMDB](../screenshots/cmdb-outils-administration.png)

## 🔌 API

| Requête | Réponse |
|---|---|
| `GET /api/health` | état, nombre d'applications et d'outils, date du catalogue |
| `GET /api/applications` | toutes les applications |
| `GET /api/applications/<nom>` | une application (404 si inconnue) |
| `PUT /api/applications/<nom>` | modifie une application (400 avec le motif si une règle n'est pas respectée) |
| `GET /api/admin-tools` | outils d'administration des accès |
| `GET /api/admin-tools/<nom>` | un outil (404 si inconnu) |
| `PUT /api/admin-tools/<nom>` | modifie un outil : mêmes champs et mêmes contrôles qu'une application |
| `GET /api/access-committee` | comité des accès, destinataire des escalades |
| `POST`, `PATCH`, `DELETE` | 405 : pas de création ni de suppression |

Le service ([`cmdb/server.py`](cmdb/server.py), page [`cmdb/static/index.html`](cmdb/static/index.html))
n'utilise que la bibliothèque standard Python et la page aucune bibliothèque externe. La fiche de
Paiements-SEPA, en JSON dans le navigateur (`http://localhost:8090/api/applications/Paiements-SEPA`) :

![Fiche Paiements-SEPA servie par l'API de la CMDB](../screenshots/cmdb-fiche-paiements-sepa.png)

## 🔗 Branchement sur la recertification

La CMDB est la **source de vérité** des applications. [`Sync-FromCmdb.ps1`](../Sync-FromCmdb.ps1)
l'interroge, signale les écarts avec les fichiers du dépôt, puis régénère `app-criteria.json`
(critères de criticité), `app-owners.json` (propriétaires, suppléants, adresses) et `admin-tools.json`
(outils d'administration des accès, classés ensuite par `Update-AppCriticality.ps1`). Ces fichiers
restent des copies versionnées : une campagne se rejoue sans la CMDB et l'historique git montre ce
qui a changé dans le catalogue.

Exemple, testé depuis l'API : le propriétaire de Marketing change et des données sensibles sont
déclarées.

```
CMDB http://localhost:8090 : 22 applications, 5 outils d'administration des accès (catalogue mis à jour le 2026-12-20)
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

## ✅ Tests

[`tests/test_server.py`](tests/test_server.py) démarre le vrai serveur sur une copie du catalogue et l'interroge
comme l'interface et `Sync-FromCmdb.ps1` : lecture (applications, outils, casse ignorée, 404), règles de modification
(suppléant distinct, adresse valide, critères vrai ou faux, statut, aucune écriture en cas de refus), enregistrement daté,
périmètre d'un outil non modifiable par l'API, création et suppression refusées. Lancé à chaque push par la CI
([`cmdb.yml`](../.github/workflows/cmdb.yml)), bibliothèque standard Python uniquement.

```bash
python -B cmdb-lab/tests/test_server.py
```

## ⚠️ Limites

- Pas d'authentification ni d'historique des modifications : acceptable pour un service qui n'écoute
  que sur `127.0.0.1`, pas pour une vraie CMDB, qui trace qui a changé quoi.
- Pas de création ni de suppression d'application depuis l'interface : le périmètre des
  applications vient de l'audit de l'annuaire (21 à l'origine ; HealthSide, créée par anticipation le 20/12/2026 par `New-LabApplication.ps1` pour la campagne de janvier 2027, est la 22e).
- MailHog garde les messages en mémoire : ils disparaissent à l'arrêt du conteneur.
