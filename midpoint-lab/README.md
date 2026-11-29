# 🧪 midPoint Lab : gouvernance des identités sur une plateforme IGA

<p align="center"><img src="captures/logo-midpoint.png" alt="midPoint" width="190"><br><sub>Logo : marque d'Evolveum</sub></p>

![midPoint](https://img.shields.io/badge/midPoint-4.10.5-0b6fa4?style=for-the-badge)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![IAM](<https://img.shields.io/badge/IAM-Gouvernance%20des%20acc%C3%A8s-0d1117?style=for-the-badge>)
![Okta](https://img.shields.io/badge/Okta-OIDC%20%C2%B7%20MFA-007DC1?style=for-the-badge&logo=okta&logoColor=white)

![Démarrage de midPoint 4.10.5](captures/01-demarrage-4.10.5.png)

Ce laboratoire rejoue sur une plateforme **IGA** (*Identity Governance and Administration*,
[Evolveum midPoint](https://evolveum.com/midpoint/)) le cycle de vie et la recertification des accès
que les scripts PowerShell de ce dépôt traitent à la main. L'objectif est de **comparer les deux
approches** : ce que chacune détecte, comment elle trace et comment elle remédie, sur un annuaire et des
règles identiques.

midPoint se lance en une commande, avec des données **fictives**. La comparaison suppose un annuaire
Active Directory de test, qui n'est pas fourni.

## 📊 Résultat : scripts PowerShell contre midPoint

Les mêmes contrôles, sur le même annuaire de test : 102 comptes dans l'inventaire des scripts, 108 lus
par midPoint (6 comptes machine en plus), 61 groupes d'application.

Un accès est **direct** quand la personne est membre du groupe de l'application, **indirect** quand elle
est membre d'un autre groupe lui-même inclus dans celui de l'application (groupes imbriqués). Les scripts
sont lancés de deux façons : en suivant les accès indirects (option `-ResolveNested`), et sans, ce qui les
place sur le même périmètre que midPoint.

| Contrôle | Scripts PowerShell, accès directs et indirects | Scripts PowerShell, accès directs seulement | midPoint (accès directs) |
|---|---|---|---|
| Comptes et états | référence | référence | identique sur les 102 comptes communs |
| Comptes orphelins         | 6                          | 6                  | ✅ 6                                    |
| Leavers encore actifs     | 2                          | 2                  | ✅ 2                                    |
| Désactivé avec accès   | 1                          | 1                  | ✅ 1                                    |
| Appartenances aux groupes | 166                        | 158                | ✅ 158 (les mêmes)                     |
| Violations SoD (12 règles validées) | 14                         | 13                 | ✅ 13, détectées par des règles d'exclusion natives ; tout nouveau cumul est soumis à approbation |
| Rôles alibi (sans membre) | 2 | 2 | ⚠️ 7 : les mêmes 2, plus 5 rôles dont le seul membre est un groupe imbriqué |
| Comptes dormants          | 1                          | 1                  | ❓ donnée trop pauvre                  |

**À périmètre égal (accès directs), midPoint égale les scripts** sur les orphelins, les leavers, les comptes désactivés,
les appartenances et la SoD. Deux écarts subsistent, expliqués :

- **Groupes imbriqués** : midPoint ne les suit pas tant que la hiérarchie n'est pas modélisée (8
  appartenances et 1 violation SoD de moins que les scripts qui suivent les accès indirects).
- **Rôles alibi, cas des rôles sans membre** : un rôle dont le seul membre est un groupe imbriqué (`G-ROLE-…`) est vide pour
  midPoint, qui ne compte que des utilisateurs, mais pas pour le script, qui compte le groupe comme
  membre. Les 5 rôles en plus sont dans ce cas : `Achats-Admin`, `Credit-Admin`, `KYC-Admin`,
  `Paiements-Admin` et `Tresorerie-Admin`.

**Conclusion.** Les deux approches couvrent les mêmes besoins : détecter, tracer, remédier. Elles
diffèrent par la méthode.

| Besoin | Scripts PowerShell | midPoint |
|---|---|---|
| Détection | un script par contrôle, à la demande | règles de politique natives pour la SoD ([`Set-MidpointSoDPolicies.ps1`](Set-MidpointSoDPolicies.ps1)), requêtes pour les autres contrôles |
| Traçabilité | fichiers CSV produits à chaque exécution | journal d'audit de chaque opération |
| Remédiation | liste de révocations à exécuter (`Remediation_Actions.csv`) | révocation appliquée à la clôture |
| Adaptation | modification du code | interface, puis XML à la main |

Sur la détection, à périmètre égal, les résultats sont les mêmes, et les scripts font mieux tant que la
hiérarchie des groupes n'est pas modélisée dans midPoint. Les lignes traçabilité et remédiation
s'appuient sur la campagne de certification native (révocation appliquée dans l'AD, journal d'audit).

Le détail des mesures est dans [docs/active-directory.md](docs/active-directory.md).

## 🛡️ Séparation des tâches : détection et approbation natives

Les règles SoD du dépôt ([`sod-rules.json`](../sod-rules.json)) sont traduites en **règles d'exclusion
natives** de midPoint par [`Set-MidpointSoDPolicies.ps1`](Set-MidpointSoDPolicies.ps1), qui lance ensuite le
recalcul des utilisateurs et liste les violations relevées par midPoint lui-même :

![Exécution de Set-MidpointSoDPolicies.ps1 avec les 19 règles](captures/69-sod-script-19-regles.png)

Les 19 règles (12 validées, 7 « À valider ») couvrent les 9 archétypes du modèle de rôles. Comparaison
avec le script PowerShell, avant et après les révocations de la recertification, vérifiées dans
l'annuaire ([`Test-RemediationApplied.ps1`](../Test-RemediationApplied.ps1)) :

| | Script PowerShell | midPoint | Communes |
|---|---|---|---|
| Avant les révocations | 21 | 20 | 20 |
| Après les révocations | 18 | 18 | 18 |

Aucune violation n'est propre à midPoint. Avant les révocations, la seule différence est un accès obtenu
par un groupe imbriqué (`Cecile Durand`, Admin Coeur bancaire) ; sa révocation dans le groupe imbriqué
fait converger les deux outils.

Deux contrôles préventifs sont possibles ; ils sont comparés sur la règle « Paiements — Initiateur + Validateur » :

| Blocage (`enforcement`) : écarté | Approbation (`approval`) : retenue |
|---|---|
| ![Refus de l'attribution](captures/66-sod-enforcement-refus.png) | ![Demande en attente d'approbation](captures/67-sod-approbation-en-attente.png) |
| Le cumul est refusé, mais les comptes **déjà** en violation deviennent impossibles à modifier, même pour les désactiver. | Le cumul attend la décision de l'approbateur ; les comptes existants restent recalculables, et un cumul justifié peut être accordé et tracé. |

L'approbation s'applique aux règles validées ; une règle « À valider » est seulement détectée. Le parcours
complet (règle sur le rôle, violation dans la vue XML, tâche de recalcul) est dans
[docs/active-directory.md](docs/active-directory.md).

## ✅ Campagne de certification native, révocation appliquée dans l'AD

La recertification se mène aussi en campagne native dans midPoint, sur Paiements-SEPA
([`Set-MidpointCertification.ps1`](Set-MidpointCertification.ps1)) : la propriétaire des rôles décide
dans l'écran de revue, et à la clôture midPoint **retire lui-même le groupe dans l'AD**, grâce à un
droit d'écriture limité à l'attribut `member` de ces 4 groupes. Deux révocations (un compte orphelin,
un leaver encore actif), vérifiées directement dans l'annuaire.

![Campagne close : 2 révocations remédiées](captures/75-certif-campagne2-remediee.png)

Quatre constats, détaillés dans [docs/certification.md](docs/certification.md) : sans provisioning, la
révocation est reprise au prochain import ; modifier un rôle demande l'accord de son propriétaire ;
midPoint laisse le propriétaire revoir son propre accès ; un accès par groupe imbriqué
(`adm-mfabre`, Paiements-Admin) échappe à la campagne.

## 🔐 Connexion par Okta, avec deux facteurs

midPoint administre les accès de toutes les applications : il est classé Très élevé, et sa connexion
passe par **Okta (OpenID Connect) avec deux facteurs** ([`Set-MidpointOktaSso.ps1`](Set-MidpointOktaSso.ps1)).
L'administration courante se fait sur `/midpoint/auth/okta` ; le mot de passe local `administrator`
ne reste qu'en accès de secours. Le compte midPoint porte l'identifiant Okta de l'utilisatrice, pas son
adresse.

Configuration et diagnostic : [docs/okta-sso.md](docs/okta-sso.md).

Une prise en main de midPoint sur un CSV fictif (import, corrélation, rôles, campagne de certification,
départ) est décrite dans [docs/exercices.md](docs/exercices.md).

## 🔑 Compte de service du connecteur : sous coffre, rotation coordonnée

`svc-midpoint`, le compte avec lequel la ressource « AD society » lit et écrit l'annuaire, est une
identité non humaine comme une autre : propriétaire nominatif (Lucas Baron), secret au coffre
d'[IAM-JIT-PAM](https://github.com/Anne-LaureS/IAM-JIT-PAM), rotation. Mais son mot de passe est aussi
dans la ressource midPoint : le changer dans l'annuaire seul arrêterait la synchronisation.
[`Rotate-MidpointServiceAccount.ps1`](Rotate-MidpointServiceAccount.ps1) fait les quatre étapes ensemble,
et s'arrête au premier échec :

```powershell
.\Rotate-MidpointServiceAccount.ps1 -AdCredential (Get-Credential SOCIETY\Administrateur) -MidpointCredential (Get-Credential administrator)
```

```text
  1. svc-midpoint entre au coffre (valeur provisoire)
  2. nouveau mot de passe posé dans l'annuaire et le coffre (2026-11-29 19:29:07)
  3. ressource midPoint « AD society » mise à jour
  4. test de connexion de la ressource : success
```

Le mot de passe, aléatoire (20 caractères), ne s'affiche jamais : il passe du coffre à l'API REST de
midPoint, qui le chiffre à son tour. Le retrait du coffre est consigné avec son motif. Entre les étapes
2 et 3, midPoint ne peut plus se connecter : la rotation se lance hors des tâches de synchronisation.
Ce compte a été mis sous coffre à la suite de la
[revue des identités non humaines](../README.md#-identités-non-humaines).
## 🏗️ Architecture

```mermaid
flowchart LR
    AD[("Active Directory<br/>DC1.society.local")]:::ad -->|connecteur AD<br/>comptes, groupes| MP
    RH[("hr_referentiel.csv<br/>référentiel RH simulé")]:::ad -->|connecteur CSV<br/>rapprochement par login| MP
    subgraph MP["🔁 midPoint 4.10.5"]
        direction TB
        U["Utilisateurs"]:::rec --- RO["Rôles issus<br/>des groupes"]:::rec
    end
    MP -.->|écriture limitée :<br/>membres des 4 groupes<br/>Paiements-SEPA| AD
    MP --- PG[("PostgreSQL 16")]:::ad
    style MP fill:#f0fdf4,stroke:#16a34a
  classDef risk fill:#fee2e2,stroke:#dc2626,stroke-width:2px,color:#7f1d1d
  classDef value fill:#ffffff,stroke:#1f2328,stroke-width:2px,color:#1f2328
  classDef ad fill:#ffffff,stroke:#8c959f,stroke-dasharray:4 3,color:#1f2328
  classDef aud fill:#ccfbf1,stroke:#0d9488,stroke-width:2px,color:#1f2328
  classDef rec fill:#dcfce7,stroke:#16a34a,stroke-width:2px,color:#1f2328
  classDef jml fill:#fef9c3,stroke:#ca8a04,stroke-width:2px,color:#1f2328
  classDef pam fill:#ffedd5,stroke:#ea580c,stroke-width:2px,color:#1f2328
  classDef okta fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1f2328
  classDef bind fill:#fce7f3,stroke:#db2777,stroke-width:2px,color:#1f2328
  classDef k8s fill:#ede9fe,stroke:#7c3aed,stroke-width:2px,color:#1f2328
  classDef gov fill:#e2e8f0,stroke:#475569,stroke-width:2px,color:#1f2328
```

## 🚀 Démarrage

**Prérequis** : Docker Desktop démarré, environ 4 Go de mémoire libres, 300 Mo à télécharger au
premier lancement.

```bash
cd midpoint-lab
./lab.sh up        # crée .env avec un mot de passe aléatoire, puis démarre
docker compose logs -f midpoint_server    # attendre le message de démarrage, puis Ctrl+C
```

Interface : [http://localhost:8888/midpoint](http://localhost:8888/midpoint) (liée à `127.0.0.1`, non exposée).

> Le port est **8888** : sous Windows, 8080 est souvent réservé par le système. Pour en changer,
> définir `MP_PORT` dans `.env` puis `./lab.sh stop && ./lab.sh up`.

La connexion courante passe par **Okta, avec deux facteurs** : http://localhost:8888/midpoint/auth/okta
(voir [docs/okta-sso.md](docs/okta-sso.md)).

<img src="captures/76-okta-connexion-midpoint.png" alt="Page de connexion Okta pour Lab - midPoint" width="360">

Le compte local `administrator` sert au premier démarrage, avant la configuration d'Okta, et en accès de
secours sur http://localhost:8888/midpoint. midPoint n'a plus de mot de passe par défaut depuis la
4.8.1 : il en génère un au premier démarrage, lisible dans ses journaux.

```bash
docker compose logs midpoint_server 2>&1 | grep "Administrator initial password"
```

## 🚧 Limites

- Les **groupes imbriqués** ne sont pas modélisés : les appartenances indirectes sont invisibles, ce
  qui explique à lui seul les écarts sur les appartenances, la SoD et les rôles vides.
- Le **rapprochement par login** est fragile (un compte renommé n'est pas retrouvé) : un identifiant
  stable serait nécessaire.
- Hors SoD, les contrôles de la comparaison sont des **requêtes** sur la base de midPoint, pas des
  rapports natifs. La SoD, elle, est évaluée par des règles d'exclusion natives : détection (`record`)
  et approbation des nouveaux cumuls (`approval`). Le blocage (`enforcement`) a été testé puis écarté :
  il immobilise les comptes déjà en violation (voir [docs/active-directory.md](docs/active-directory.md)).
- midPoint s'arrête si l'**horloge recule** de plus de 10 secondes : sous Windows + WSL, resynchroniser
  l'heure de Windows (voir [docs/active-directory.md](docs/active-directory.md)).
- Les comptes dormants ne peuvent pas être évalués : l'annuaire de test n'a que 4 dates de connexion.
- Le connecteur AD **n'écrit que dans les 4 groupes Paiements-SEPA** (attribut `member`) : partout
  ailleurs, midPoint reste en lecture, et une révocation décidée dans midPoint n'atteint pas l'AD.
- La connexion par **mot de passe local reste ouverte** en accès de secours : en production, elle serait
  restreinte et surveillée (voir [docs/okta-sso.md](docs/okta-sso.md)).
- **Auto-revue** : midPoint confie au propriétaire d'un rôle la revue de son propre accès ; à
  configurer si on veut l'éviter (voir [docs/certification.md](docs/certification.md)).

## 🧹 Arrêt et nettoyage

```bash
./lab.sh stop      # arrête, conserve les données
./lab.sh clean     # remise à zéro complète : conteneurs, réseau, volumes ET .env
./lab.sh status    # conteneurs, volumes, présence du .env
```

`clean` demande une confirmation et vérifie qu'il ne reste aucun volume. Il supprime aussi le
`.env` : le mot de passe de la base est lié au volume, les deux partent donc ensemble. Le script
`up` refuse de démarrer si un `.env` manque alors que des volumes existent, ce qui évite le
désaccord entre mot de passe et base.

## 📸 État final

124 utilisateurs (113 actifs), 74 rôles dont 67 issus des groupes de l'annuaire, 3 ressources (Active
Directory, référentiel RH, source CSV de la prise en main) ; connexion par Okta avec deux facteurs.

![Tableau de bord final](captures/61-tableau-de-bord-final.png)

## 📚 Origine et licences

Le `docker-compose.yml` est dérivé de [Evolveum/midpoint-docker](https://github.com/Evolveum/midpoint-docker)
(Apache-2.0). midPoint est publié par Evolveum sous EUPL-1.2 ou ultérieure. Le contenu de ce dossier
suit la licence MIT du dépôt.
