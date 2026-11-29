# 🧪 midPoint Lab : gouvernance des identités sur une plateforme IGA

![midPoint](https://img.shields.io/badge/midPoint-4.10.5-0b6fa4?style=for-the-badge)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![IAM](<https://img.shields.io/badge/IAM-Gouvernance%20des%20acc%C3%A8s-0d1117?style=for-the-badge>)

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
ont été lancés deux fois : en suivant les accès indirects (option `-ResolveNested`), et sans, ce qui les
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
hiérarchie des groupes n'est pas modélisée dans midPoint. Les lignes traçabilité et remédiation ont été
constatées lors de la prise en main (campagne de certification, révocation appliquée, journal d'audit).

Le détail des mesures est dans [docs/active-directory.md](docs/active-directory.md).

## 🛡️ Séparation des tâches : détection et approbation natives

Les règles SoD du dépôt ([`sod-rules.json`](../sod-rules.json)) sont traduites en **règles d'exclusion
natives** de midPoint par [`Set-MidpointSoDPolicies.ps1`](Set-MidpointSoDPolicies.ps1), qui lance ensuite le
recalcul des utilisateurs et liste les violations relevées par midPoint lui-même :

![Exécution de Set-MidpointSoDPolicies.ps1 avec les 19 règles](captures/69-sod-script-19-regles.png)

Avec les 19 règles (12 validées, 7 « À valider »), midPoint relève **20 violations** et le script PowerShell
21 : 20 en commun, aucune propre à midPoint ; la différence est un accès obtenu par un groupe imbriqué.
Les 4 dernières règles (attribuer un accès, créer des comptes, modifier une donnée de référence, déployer,
chacune contre l'approbation) portent sur 6 groupes ajoutés à l'annuaire : un nouvel import des groupes
puis des comptes les a fait entrer dans midPoint (74 rôles), et chacune de leurs violations est relevée
des deux côtés.

**Après les révocations de la recertification.** Les révocations vérifiées dans l'annuaire
([`Test-RemediationApplied.ps1`](../Test-RemediationApplied.ps1)) ont retiré trois cumuls Critique, dont
celui de `Cecile Durand`, obtenu par un groupe imbriqué. Un nouvel import des comptes a fait disparaître
les attributions retirées dans midPoint, et le recalcul relève **18 violations, les mêmes que le
script** : 18 en commun, aucun écart. L'accès indirect qui faisait la seule différence n'existe plus.

Deux contrôles préventifs ont été testés sur la règle « Paiements — Initiateur + Validateur » :

| Blocage (`enforcement`) : testé, écarté | Approbation (`approval`) : retenue |
|---|---|
| ![Refus de l'attribution](captures/66-sod-enforcement-refus.png) | ![Demande en attente d'approbation](captures/67-sod-approbation-en-attente.png) |
| Le cumul est refusé, mais les comptes **déjà** en violation deviennent impossibles à modifier, même pour les désactiver. | Le cumul attend la décision de l'approbateur ; les comptes existants restent recalculables, et un cumul justifié peut être accordé et tracé. |

L'approbation s'applique aux règles validées ; une règle « À valider » est seulement détectée. Le parcours
complet (règle sur le rôle, violation dans la vue XML, tâche de recalcul) est dans
[docs/active-directory.md](docs/active-directory.md).

## ✅ Campagne de certification native, révocation appliquée dans l'AD

La recertification des scripts a été rejouée dans midPoint sur Paiements-SEPA
([`Set-MidpointCertification.ps1`](Set-MidpointCertification.ps1)) : la propriétaire des rôles décide
dans l'écran de revue, et à la clôture midPoint **retire lui-même le groupe dans l'AD**, grâce à un
droit d'écriture limité à l'attribut `member` de ces 4 groupes. Deux révocations (un compte orphelin,
un leaver encore actif), vérifiées ensuite directement dans l'annuaire.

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

Avant cette comparaison, une prise en main de midPoint a été faite sur un CSV fictif (import, corrélation,
rôles, campagne de certification, départ) : [docs/exercices.md](docs/exercices.md).

## 🏗️ Architecture

```mermaid
flowchart LR
    AD[("Active Directory<br/>DC1.society.local")] -->|connecteur AD<br/>comptes, groupes| MP
    RH[("hr_referentiel.csv<br/>référentiel RH simulé")] -->|connecteur CSV<br/>rapprochement par login| MP
    subgraph MP["midPoint 4.10.5"]
        direction TB
        U[Utilisateurs] --- RO[Rôles issus<br/>des groupes]
    end
    MP -.->|écriture limitée :<br/>membres des 4 groupes<br/>Paiements-SEPA| AD
    MP --- PG[("PostgreSQL 16")]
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

121 utilisateurs (112 actifs), 68 rôles dont 61 issus des groupes, 3 ressources. Après l'ajout des
6 groupes des 4 dernières règles SoD : 123 utilisateurs (112 actifs), 74 rôles dont 67 issus des groupes.

![Tableau de bord final](captures/61-tableau-de-bord-final.png)

## 📚 Origine et licences

Le `docker-compose.yml` est dérivé de [Evolveum/midpoint-docker](https://github.com/Evolveum/midpoint-docker)
(Apache-2.0). midPoint est publié par Evolveum sous EUPL-1.2 ou ultérieure. Le contenu de ce dossier
suit la licence MIT du dépôt.
