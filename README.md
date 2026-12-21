# 🔁 IAM Access Recertification

![PowerShell](https://img.shields.io/badge/PowerShell-5391FE?style=for-the-badge&logo=powershell&logoColor=white)
[![Tests](https://img.shields.io/github/actions/workflow/status/Anne-LaureS/IAM-Access-Recertification/tests.yml?branch=main&style=for-the-badge&label=Tests%205.1%20%C2%B7%207&logo=githubactions&logoColor=white)](https://github.com/Anne-LaureS/IAM-Access-Recertification/actions/workflows/tests.yml)
![IAM](https://img.shields.io/badge/IAM-Access%20Governance-0d1117?style=for-the-badge)
[![midPoint](https://img.shields.io/badge/midPoint-comparaison%20IGA-0b6fa4?style=for-the-badge)](midpoint-lab/README.md)
![Cross Platform](https://img.shields.io/badge/Cross%20Platform-Windows%20%7C%20Linux%20%7C%20macOS-6e40c9?style=for-the-badge)
[![Licence MIT](https://img.shields.io/badge/Licence-MIT-0d1117?style=for-the-badge)](LICENSE)
![CMDB](https://img.shields.io/badge/CMDB-lab%20HTTP-0d1117?style=for-the-badge)
![Okta](https://img.shields.io/badge/Okta-OIDC%20%C2%B7%20MFA-007DC1?style=for-the-badge&logo=okta&logoColor=white)

Boîte à outils PowerShell open source de gouvernance des accès IAM, inspirée des campagnes de
recertification type SailPoint IdentityIQ. Elle **ferme la boucle** de l'audit d'accès :

1. **Détecter** les violations de séparation des tâches (SoD)
2. **Repérer** les rôles « alibi » (sans aucun membre) et les rôles quasi-vides, candidats à la revue
3. **Générer** une campagne de recertification à faire revoir par les propriétaires d'accès
4. **Traiter** la campagne remplie en actions de remédiation concrètes (accès à révoquer)

Prend en entrée le CSV produit par [LDAP-App-Role-Audit](https://github.com/Anne-LaureS/LDAP-App-Role-Audit)
(ou tout export au même format Application/Role/Members). La suite logique : exécuter
réellement les révocations décidées ici (et plus largement gérer le cycle de vie des comptes,
Joiner/Mover/Leaver) : est traitée par
[IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle).

Contrairement à `LDAP-App-Role-Audit`, ces scripts ne dépendent d'aucune fonctionnalité
Windows : pur traitement CSV/JSON, testable et utilisable sous Windows, Linux ou macOS avec
PowerShell 7+.

## 🗺️ En un coup d'œil

Le risque traité (en rouge), ce que fait le dépôt, ce qu'il apporte. Une couleur par dépôt, la même dans tout le portfolio.

```mermaid
%%{init: {"themeVariables":{"fontSize":"20px"},"flowchart":{"wrappingWidth":220,"rankSpacing":8,"nodeSpacing":10,"padding":3}}}%%
flowchart LR
  R["❓ Les accès s'accumulent :<br/>cumuls incompatibles, rôles inutiles,<br/>départs oubliés, comptes techniques<br/>sans propriétaire"]:::risk
  subgraph IN[" "]
    direction TB
    AUD["🔍 LDAP-App-Role-Audit<br/>qui a accès à quoi"]:::aud
    CMDB["CMDB de lab<br/>propriétaires, criticité"]:::rec
    NHI["⏱️ IAM-JIT-PAM · 🔑 Okta<br/>coffre, applications de service"]:::pam
  end
  D["Détecter<br/>SoD, rôles alibi,<br/>dormants, identités<br/>non humaines"]:::rec
  C["Campagne priorisée<br/>par risque, un reviewer<br/>par ligne, relances<br/>par courrier"]:::rec
  PI["🎛️ PilotIAM<br/>dépôt séparé<br/>le responsable décide,<br/>l'équipe IAM approuve"]:::pilot
  X["Décider puis vérifier<br/>révocations contrôlées<br/>dans l'annuaire,<br/>preuves"]:::rec
  JML["🔄 IAM-JML-Lifecycle<br/>exécute les retraits"]:::jml
  GOV["🧭 KPI du programme"]:::gov
  V["✅ Chaque accès revu par son<br/>propriétaire, chaque écart a une<br/>échéance, chaque retrait une preuve"]:::value
  R --> D
  AUD --> D
  CMDB --> D
  NHI --> D
  D --> C --> PI --> X --> V
  X --> JML
  X --> GOV
  style IN fill:none,stroke:none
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
  classDef pilot fill:#e4dcff,stroke:#7a5cff,stroke-width:2px,color:#1f2328
  classDef gov fill:#e2e8f0,stroke:#475569,stroke-width:2px,color:#1f2328
```

## 🗂️ Structure du repo

```text
IAM-Access-Recertification/
├── .github/                                     # CI GitHub Actions (tests 5.1 et 7) (2 fichiers)
├── campagne-2/                                  # campagne 2 (close et scellée)
│   ├── cloture/                                 # liste des révocations, qualité, preuve d'audit (4 fichiers)
│   ├── regles/                                  # copie des règles appliquées (7 fichiers)
│   ├── relances/                                # messages de relance (79 fichiers)
│   ├── CertificationCampaign.csv                # lignes et décisions
│   ├── SEAL.json                                # sceau : empreinte SHA-256 de chaque fichier
│   └── SoD_Violations.csv                       # violations SoD
├── cmdb-lab/                                    # mini-CMDB du lab (propriétaires, criticité) (6 fichiers)
├── mesures/                                     # série de mesures des campagnes, en ajout seulement (1 fichier)
├── micro-certifications/                        # micro-certifications des Movers (1 fichier)
├── midpoint-lab/                                # lab midPoint (comparaison avec un outil IGA) (63 fichiers)
├── nhi/                                         # revue des identités non humaines (5 fichiers)
├── releves/                                     # relevés datés de l'annuaire (39 fichiers)
├── sample-data/                                 # données du lab pour rejouer la chaîne (14 fichiers)
├── screenshots/                                 # captures (12 fichiers)
├── tests/                                       # tests Pester
│   ├── Nhi.Tests.ps1                            # identités non humaines
│   ├── Quality.Tests.ps1                        # analyse statique de tous les scripts (PSScriptAnalyzer)
│   ├── Regression.Tests.ps1                     # chaîne rejouée, campagne 2 avec ses règles
│   ├── Releve.Tests.ps1                         # relevé daté
│   ├── Revocation.Tests.ps1                     # révocations hors délai, compte orphelin
│   ├── Rules.Tests.ps1                          # criticité, SoD, campagne, clôture
│   ├── Seal.Tests.ps1                           # scellement des campagnes
│   └── TestHelpers.ps1                          # doublures communes aux tests
├── .gitattributes                               # fins de ligne
├── admin-tools.json                             # outils d'administration des accès
├── Add-CampaignMetrics.ps1                      # ajoute le point d'une campagne à la série de mesures
├── Alibi_Roles_Candidates.csv                   # rôles alibi candidats
├── app-criteria.json                            # critères de criticité
├── app-criticality.json                         # criticité par application
├── app-owners.json                              # propriétaires et suppléants
├── Build-HrReferential.ps1                      # construit le référentiel RH du lab
├── Campaign_Evidence.json                       # preuve d'audit de la campagne 1
├── CampaignSeal.Common.ps1                      # fonctions communes du scellement
├── Candidate_SoD_Rules_Archetypes_Evidence.csv  # preuves des règles par archétype
├── Candidate_SoD_Rules_Archetypes.json          # règles candidates par archétype
├── Candidate_SoD_Rules_Evidence.csv             # preuves des règles candidates
├── Candidate_SoD_Rules.json                     # règles SoD candidates
├── CertificationCampaign.csv                    # campagne 1 : une ligne par personne et accès
├── Complete-CertificationCampaign.ps1           # clôture : révocations, qualité de la revue, preuve d'audit
├── Disable-OrphanAccount.ps1                    # désactive un compte orphelin
├── Dormant_Accounts.csv                         # comptes dormants
├── Find-AlibiRoles.ps1                          # repère les rôles définis mais peu ou pas utilisés (alibi)
├── Find-CandidateSoDRules.ps1                   # propose des règles SoD à partir des cumuls réels
├── Find-CrossAppAdminOverlap.ps1                # repère les cumuls d'un rôle d'administration entre applications (règles SoD candidates)
├── Find-DormantAccounts.ps1                     # repère les comptes dormants
├── Find-SoDViolations.ps1                       # détecte les violations SoD, dérogations et échéances comprises
├── Get-NonHumanIdentityReview.ps1               # revue des identités non humaines
├── Invoke-Revocation.ps1                        # applique les retraits de groupe (aperçu, puis -Apply)
├── LICENSE                                      # Licence MIT
├── New-Campaign.ps1                             # crée campagne-N avec une copie datée des règles
├── New-CertificationCampaign.ps1                # génère la campagne : reviewer, score, priorité
├── New-LabApplication.ps1                       # crée une application du lab (OU, rôles, fiche CMDB) : aperçu, puis -Apply
├── New-MoverMicroCertification.ps1              # micro-certification d'un Mover
├── New-Releve.ps1                               # relevé daté de l'annuaire, en lecture seule
├── New-ReviewReminders.ps1                      # relances par reviewer (fichiers, envoi SMTP en option)
├── nhi-policy.json                              # politique des identités non humaines
├── PSScriptAnalyzerSettings.psd1                # réglages de l'analyse statique
├── README.md                                    # ce document
├── Remediation_Actions.csv                      # révocations de la campagne 1 et leurs échéances
├── Remediation_Execution_Log.csv                # retraits exécutés (tickets)
├── Remediation_Verification.csv                 # vérification des révocations
├── Review_Quality.csv                           # qualité de la revue
├── Seal-Campaign.ps1                            # scelle une campagne close (SEAL.json)
├── SoD_Violations.csv                           # violations SoD de la campagne 1
├── sod-archetypes.json                          # archétypes de rôles pour les règles SoD
├── sod-exceptions.json                          # dérogations SoD datées
├── sod-rules-examples.json                      # exemples de règles
├── sod-rules.json                               # règles SoD validées
├── Sync-FromCmdb.ps1                            # fait de la CMDB la source de vérité des applications
├── Test-CampaignSeal.ps1                        # vérifie qu'une campagne scellée est intacte
├── Test-RemediationApplied.ps1                  # compare les révocations décidées à l'annuaire
├── Untreated_Actions.csv                        # lignes non traitées et décision par défaut
└── Update-AppCriticality.ps1                    # déduit la criticité des applications
```

## ⚙️ Les scripts (dans l'ordre d'exécution)

| # | Script | Rôle | Sortie |
|---|---|---|---|
| 0 | [`Find-CrossAppAdminOverlap.ps1`](Find-CrossAppAdminOverlap.ps1) | *(optionnel)* Amorce des règles SoD candidates quand `sod-rules.json` n'existe pas encore | `Candidate_SoD_Rules.json`, `Candidate_SoD_Rules_Evidence.csv` |
| 00 | [`Sync-FromCmdb.ps1`](Sync-FromCmdb.ps1) | Interroge la CMDB ([`cmdb-lab/`](cmdb-lab)), signale les écarts (propriétaire, suppléant, critères) et régénère les fichiers des applications et des outils d'administration des accès | `app-criteria.json`, `app-owners.json`, `admin-tools.json` |
| 0a | [`Update-AppCriticality.ps1`](Update-AppCriticality.ps1) | Déduit la criticité de chaque application de critères déclarés et détectés et celle des outils d'administration des accès de ce qu'ils administrent | `app-criticality.json` |
| 0b | [`Find-CandidateSoDRules.ps1`](Find-CandidateSoDRules.ps1) | *(optionnel)* Propose des règles SoD candidates au sein d'une même application, par archétypes de conflits entre familles de rôles ([`sod-archetypes.json`](sod-archetypes.json)) | `Candidate_SoD_Rules_Archetypes.json`, `Candidate_SoD_Rules_Archetypes_Evidence.csv` |
| - | *(revue métier des candidats, puis écriture de `sod-rules.json`)* | | |
| 1 | [`Find-SoDViolations.ps1`](Find-SoDViolations.ps1) | Détecte les personnes cumulant deux accès déclarés incompatibles, avec niveau de risque, criticité de l'application, dérogation et échéance | `SoD_Violations.csv` |
| 2 | [`Find-AlibiRoles.ps1`](Find-AlibiRoles.ps1) | Repère les rôles vides ou quasi-vides, candidats à nettoyer | `Alibi_Roles_Candidates.csv` |
| 2a | [`Build-HrReferential.ps1`](Build-HrReferential.ps1) | *(prépare l'entrée de 2b)* Reconstruit le référentiel RH depuis des sources indépendantes de l'annuaire : état de base du personnel, flux RH rejoués, registre des comptes techniques | `HR_Referential.csv` |
| 2b | [`Find-DormantAccounts.ps1`](Find-DormantAccounts.ps1) | Détecte les comptes dormants, orphelins, leavers encore actifs et désactivés qui gardent des accès (croise inventaire des comptes, audit des rôles et référentiel RH) | `Dormant_Accounts.csv` |
| 3 | [`New-CertificationCampaign.ps1`](New-CertificationCampaign.ps1) | Génère une feuille de revue (1 ligne par personne + accès) : reviewer attribué sans auto-revue ([`app-owners.json`](app-owners.json)), signaux de risque, priorité et recommandation par ligne | `CertificationCampaign_AAAA-MM-JJ.csv` |
| - | *(remplissage manuel des colonnes Decision et DecidedOn par les reviewers)* | | |
| 4 | [`Complete-CertificationCampaign.ps1`](Complete-CertificationCampaign.ps1) | Traite la feuille remplie : révocations, contrôle de la qualité de la revue, règle de clôture des lignes non traitées, preuve d'audit | `Remediation_Actions.csv`, `Review_Quality.csv`, `Untreated_Actions.csv`, `Campaign_Evidence.json` |
| 5 | [`Test-RemediationApplied.ps1`](Test-RemediationApplied.ps1) | Vérifie dans un nouvel audit de l'annuaire que chaque révocation a réellement été faite, contre le journal d'exécution et l'échéance | `Remediation_Verification.csv` |
| 6 | [`New-ReviewReminders.ps1`](New-ReviewReminders.ps1) | Prépare et, avec `-Send`, envoie par SMTP les relances d'une campagne en cours : un dossier par reviewer (ses lignes, les plus risquées d'abord) et le message, du lancement à l'escalade | `relances/Reminders.csv`, `<reviewer>.csv`, `<reviewer>.txt` |
| 7 | [`New-MoverMicroCertification.ps1`](New-MoverMicroCertification.ps1) | Revue au fil de l'eau : micro-campagne déclenchée par un mouvement interne (rapport JML), sur les seuls accès que le mouvement ne justifie plus | `MoverMicroCertification.csv` |
| 8 | [`Get-NonHumanIdentityReview.ps1`](Get-NonHumanIdentityReview.ps1) | Revue des identités non humaines (comptes de service et de test, secrets du coffre, jetons d'API et applications de service Okta) selon [`nhi-policy.json`](nhi-policy.json) : propriétaire, âge du secret, coffre, usage, déclaration, risque, reviewer ([détail](#-identités-non-humaines)) | `nhi/NHI_Review.csv` |

## 🗂️ CMDB du lab

Le catalogue des applications (propriétaire, suppléant, critères de criticité déclarés par le métier) est
tenu dans une **CMDB de lab**, avec une interface web et une API HTTP ([`cmdb-lab/`](cmdb-lab)) : c'est la
source de vérité dont `Sync-FromCmdb.ps1` tire `app-criteria.json` et `app-owners.json` et donc la
criticité, les reviewers et les adresses des relances.

![Catalogue des applications dans la CMDB](screenshots/cmdb-interface-catalogue.png)

Chaque fiche se modifie dans l'interface, avec des contrôles (suppléant distinct du propriétaire, login
et adresse valides). C'est là que sont déclarés, par exemple, l'impact financier et les données sensibles
d'ERP, qui le classent Très élevé dans toute la chaîne :

<img src="screenshots/cmdb-interface-fiche-erp.png" alt="Fiche ERP modifiée dans l'interface de la CMDB" width="460">

**Outils d'administration des accès.** midPoint, le bastion, le coffre et le JIT, Okta et Wazuh sont aussi dans
la CMDB, à part des 22 applications métier : propriétaire, suppléant, dépôt et ce qu'ils administrent. Ils
n'entrent pas dans les campagnes de recertification métier, mais `Update-AppCriticality.ps1` les classe : un
outil qui attribue ou ouvre des accès hérite de la criticité la plus haute de ce qu'il administre (« * » :
toutes les applications de l'annuaire ; Okta, qui ouvre midPoint et le bastion, hérite de leur criticité).
Les autres sont classés sur leurs critères déclarés : Wazuh, en lecture seule, est Élevé (données
sensibles). Cette criticité fixe le MFA exigé par Okta ([Okta-SSO-Debug-Lab](https://github.com/Anne-LaureS/Okta-SSO-Debug-Lab/tree/main/mfa-par-criticite)).

| Outil | Dépôt | Administre | Criticité |
|---|---|---|---|
| midPoint | IAM-Access-Recertification | toutes les applications de l'annuaire | Très élevé |
| Bastion | IAM-JIT-PAM | toutes (sessions sur le contrôleur de domaine) | Très élevé |
| Coffre et JIT | IAM-JIT-PAM | toutes (groupes à privilège, secrets d'administration) | Très élevé |
| Okta | Okta-SSO-Debug-Lab | midPoint, bastion, Wazuh, CoreBanking, CRM, Marketing | Très élevé |
| Wazuh | Kubernetes-Kind-HA-Lab | rien (lecture seule) | Élevé |

![Outils d'administration des accès dans la CMDB](screenshots/cmdb-outils-administration.png)

```bash
cd cmdb-lab && docker compose up -d    # interface : http://localhost:8090, boîte mail de test : http://localhost:8025
```
## ▶️ Utilisation

Les commandes ci-dessous s'exécutent depuis la racine du repo et sont directement à
copier-coller.

### 🌱 0. Amorcer des règles SoD candidates (optionnel, si vous n'avez pas encore de sod-rules.json)

```powershell
.\Find-CrossAppAdminOverlap.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -PrivilegeKeyword Admin -RulesOutputJson .\Candidate_SoD_Rules.json -EvidenceOutputCsv .\Candidate_SoD_Rules_Evidence.csv
```

Repère les personnes qui cumulent un rôle contenant `-PrivilegeKeyword` (`Admin` par défaut,
insensible à la casse/accents) sur **deux applications différentes ou plus** et génère une
règle SoD candidate par paire, avec la liste des personnes réellement concernées aujourd'hui
dans `Candidate_SoD_Rules_Evidence.csv` : pour prioriser la validation métier plutôt que de
partir d'une page blanche.

⚠️ **Portée volontairement limitée** : ce script ne détecte que les cumuls **privilège +
privilège** (ex: Admin sur l'application A et Admin sur l'application B). Un cumul asymétrique
(ex: Admin sur une application + simple accès Utilisateur sur une autre) peut tout autant être
un conflit métier réel, mais dépend du contexte fonctionnel des deux applications : un mot-clé
générique ne peut pas le déterminer sans risquer de multiplier les faux positifs (n'importe qui
ayant un accès ailleurs se ferait signaler). Ces cas-là restent à repérer manuellement en
inspectant l'audit, comme pour les 2 autres règles de l'exemple ci-dessous.

### 🧬 0b. Proposer des règles candidates par archétypes (optionnel)

```powershell
.\Find-CandidateSoDRules.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -RoleFamilyCsv .\sample-data\Role_Family_Mapping.csv -SoDRulesJson .\sod-rules.json
```

Complète l'étape 0, limitée aux cumuls Admin + Admin entre applications. Ici, au sein de chaque
application, deux rôles situés de part et d'autre d'un même **archétype de conflit** forment une
paire candidate. Un archétype oppose deux **familles de rôles** ([`sod-archetypes.json`](sod-archetypes.json)) ;
le rattachement de chaque rôle à sa famille vient de `Get-RoleFamilyMapping.ps1`
([LDAP-App-Role-Audit](https://github.com/Anne-LaureS/LDAP-App-Role-Audit)), copié dans
[`sample-data/Role_Family_Mapping.csv`](sample-data/Role_Family_Mapping.csv). Le même modèle de rôles
sert ainsi à classer les rôles et à détecter les conflits. Sans `-RoleFamilyCsv`, le script se replie
sur des mots-clés cherchés dans le nom et la description des rôles.

| Code | Archétype | Familles opposées | Exemple trouvé dans le lab |
|---|---|---|---|
| A1 | Créer / Initier vs Approuver | Création / saisie vs Approbation / validation | `KYC-Analyste` + `KYC-Validateur` |
| A2 | Attribuer un accès vs Approuver la demande | Attribution des accès vs Approbation / validation | `IAM-Provisioning` + `IAM-ApprobateurAcces` |
| A3 | Modifier une donnée de référence vs Valider | Modification de données de référence vs Approbation / validation | `ERP-ModificationTiers` + `ERP-Approbateur` |
| A4 | Administrer vs Auditer / Contrôler | Administration vs Contrôle / surveillance | `Security-Admin` + `SecOps-Analyste` |
| A5 | Déployer vs Approuver le changement | Déploiement / mise en production vs Approbation / validation | `ITSM-Deploiement` + `ITSM-ApprobateurChangement` |
| A6 | Paiement / Règlement vs Approbation | Exécution financière vs Approbation / validation | `Paiements-Initiateur` + `Paiements-Validateur` |
| A7 | Créer des comptes vs Approuver les accès | Création de comptes vs Approbation / validation | `IAM-CreationComptes` + `IAM-ApprobateurAcces` |
| N2 | Administrer vs Exécuter une opération métier | Administration vs Exécution financière ou Création / saisie | `CoreBanking-Admin` + `CoreBanking-Operateur` |
| N3 | Initier vs Clôturer un même flux | Exécution financière vs Exécution financière | `Tresorerie-FrontOffice` + `Tresorerie-BackOffice` |

Chaque candidate porte l'archétype, les deux familles, un niveau proposé, le statut `Candidate`, le
nombre de personnes qui cumulent déjà les deux rôles et le nom de la règle existante si la paire est
déjà au catalogue. Une candidate est à qualifier par le propriétaire de l'application avant d'entrer
dans `sod-rules.json`.

### 🔎 1. Détection des violations SoD

```powershell
.\Find-SoDViolations.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -SoDRulesJson .\sod-rules.json -ExceptionsJson .\sod-exceptions.json -AppCriticalityJson .\app-criticality.json -OutputCsv .\SoD_Violations.csv
```

Les règles SoD sont définies dans un fichier JSON, une paire d'accès incompatibles par règle
(voir [`sod-rules.json`](sod-rules.json)) :

```json
[
  {
    "RuleName": "Nom de la règle métier",
    "Access1": "Application:Role",
    "Access2": "Application:Role",
    "Archetype": "A6",
    "Level": "Critique",
    "Status": "Validée"
  }
]
```

`Archetype`, `Level` et `Status` sont facultatifs : un ancien fichier à trois champs fonctionne
toujours (niveau « Non qualifié », statut « Validée »).

**Cycle de vie d'une règle.** `Candidate` (proposée par l'étape 0 ou 0b) → `À valider` (inscrite
dans `sod-rules.json` ; ses violations sont remontées pour chiffrage, sans échéance) → `Validée`
(les délais ci-dessous s'appliquent).

**Criticité des applications.** Elle n'est pas saisie : [`Update-AppCriticality.ps1`](Update-AppCriticality.ps1)
la déduit de cinq critères et écrit [`app-criticality.json`](app-criticality.json).

```powershell
.\Update-AppCriticality.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv
```

| Critère | Origine | Effet |
|---|---|---|
| Impact financier | déclaré par le métier ([`app-criteria.json`](app-criteria.json)) | Très élevé |
| Obligation réglementaire (ex : LCB-FT) | déclaré | Très élevé |
| Données sensibles | déclaré | Élevé |
| Rôles à privilèges (`Admin`) | détecté dans l'audit | Élevé |
| Règle SoD validée sur l'application | détecté dans `sod-rules.json` | Élevé |

Sans aucun critère, l'application est **Non sensible**. Sur le lab : 7 applications Très élevé
(paiements, coeur bancaire, crédit, trésorerie, monétique, KYC, ERP), 13 Élevé (dont `IAM-Portail`, données sensibles) et 1 Non sensible
(Marketing). La déduction a corrigé le classement saisi à la main auparavant : **Helpdesk** passe de
Non sensible à Élevé, parce qu'il porte un rôle d'administration (`Helpdesk-Admin`). Une violation
prend la criticité la plus haute de ses deux applications.

**Les critères déclarés viennent de la CMDB** ([`cmdb-lab/`](cmdb-lab)). ERP, par exemple, y est déclaré à
impact financier direct et à données sensibles : il est donc Très élevé. Quand un critère change dans la
CMDB, `Sync-FromCmdb.ps1` signale l'écart et `Update-AppCriticality.ps1` reclasse l'application ; tout ce qui
dépend de la criticité suit : niveau des violations SoD, fréquence de revue et délais de révocation dans
les campagnes, règle de clôture, catalogue de provisioning d'IAM-JML-Lifecycle et dashboard.

**Dérogations.** [`sod-exceptions.json`](sod-exceptions.json) liste les cumuls acceptés
temporairement : personne, règle, dates de début et de fin, mesure compensatoire, approbateurs.
Une dérogation n'est jamais recevable sur une règle Critique et n'a plus d'effet après sa date de
fin. Les trois exemples fournis couvrent les trois cas : active, expirée, non recevable.

**Échéances**, comptées depuis la première détection :

| Niveau de la règle | Échéance |
|---|---|
| Critique | 1 jour, sans dérogation possible |
| Élevé | 5 jours, ou date de fin d'une dérogation active |
| Modéré | 15 jours sur une application Très élevé, 30 jours sinon |
| Règle « À valider » | aucune, la violation est remontée pour chiffrage |

`-Cumulate` fusionne avec le `SoD_Violations.csv` existant : une violation déjà connue garde sa
date de première détection, son échéance ne glisse donc pas d'un contrôle à l'autre et les
violations d'audits précédents (autres périmètres) sont conservées avec leur date `LastSeen`.
`-AsOf` rejoue le contrôle à une date donnée.

Un `Role` vide dans la clé (`"Application:"`) désigne l'accès direct à l'application elle-même
(pas via un rôle), au même format que la colonne `Role` de l'audit d'entrée.

[`sod-rules-examples.json`](sod-rules-examples.json) est un catalogue de règles SoD classiques
en entreprise (Finance, Achats, IT, RH, Sécurité, ITIL/SOX) : à adapter avec les vrais noms
d'application/rôle de votre annuaire ; ce ne sont que des exemples génériques, pas exécutables
tel quel contre `sample-data/`. Les règles réellement utilisées dans l'exemple ci-dessous
([`sod-rules.json`](sod-rules.json)) sont, elles, dérivées des cumuls constatés dans
`sample-data/`.

### 🎭 2. Détection des rôles alibi

```powershell
.\Find-AlibiRoles.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -MinMemberThreshold 1 -OutputCsv .\Alibi_Roles_Candidates.csv
```

Signale les rôles à 0 membre ("Vide") et ceux à `MinMemberThreshold` membre(s) ou moins
("Quasi-vide"). Ce sont des **candidats à vérifier manuellement** : sans données de dernière
activité (non disponibles via LDAP seul), le script ne peut pas confirmer qu'un rôle est
réellement obsolète, seulement qu'il mérite qu'on s'y penche.

### 💤 2b. Comptes dormants, orphelins et leavers encore actifs

```powershell
.\Find-DormantAccounts.ps1 -AccountsCsv .\sample-data\Accounts_Inventory.csv -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -ReferentialCsv .\sample-data\HR_Referential.csv -DormantDays 90 -OutputCsv .\Dormant_Accounts.csv
```

![Reconstruction du référentiel RH puis détection : 8 constats sur 7 comptes](screenshots/dormant-accounts-run.png)

Trois sources croisées, toutes en CSV (aucune connexion à l'annuaire) :
- l'**inventaire des comptes** (`Get-LdapAccountInventory.ps1` de
  [LDAP-App-Role-Audit](https://github.com/Anne-LaureS/LDAP-App-Role-Audit)) : état, création,
  dernière connexion ;
- l'**audit des rôles**, pour savoir quels accès chaque compte détient encore ;
- un **référentiel RH** (`SamAccountName`, `Status` Active/Left, `Type` Employee/Admin/Service/Test/
  Builtin, `Owner`, `LeaveDate`), la source qui dit qui est censé avoir un compte. Il doit venir de
  sources **indépendantes de l'annuaire** : un référentiel tiré de l'AD lui-même ne peut pas révéler
  un orphelin. `Build-HrReferential.ps1` l'assemble (voir ci-dessous).

#### 🧾 Construire le référentiel : `Build-HrReferential.ps1`

```powershell
.\Build-HrReferential.ps1 -BaselineCsv .\sample-data\HR_Baseline.csv -HRFeedCsv .\sample-data\HR_Feed_Sample.csv, .\sample-data\HR_Feed_Banque.csv, .\sample-data\HR_Feed_Banque_Reprise.csv -RegisterCsv .\sample-data\Technical_Accounts_Register.csv -OutputCsv .\sample-data\HR_Referential.csv
```

| Source | Contenu | Équivalent en entreprise |
|---|---|---|
| `HR_Baseline.csv` | état de base : personnel connu avant les flux (dont deux personnes parties, avec leur date) | SIRH, situation initiale |
| `HR_Feed_*.csv` | flux Joiner / Mover / Leaver, rejoués **dans l'ordre** ; l'identifiant est calculé comme `New-Joiner.ps1` (initiale + nom, sans accents) | export périodique du SIRH |
| `Technical_Accounts_Register.csv` | comptes admin, service, test et intégrés, avec type et propriétaire | CMDB / registre IT (pas le SIRH) |

Un compte de l'annuaire absent de ces trois sources est un orphelin. Les flux ne portent pas de date
de départ : `LeaveDate` n'est renseignée que pour l'état de base.

#### 🚨 Les signaux

Résultat sur le lab, ouvert en tableau (`Dormant_Accounts.csv`) :

![Dormant_Accounts.csv : 8 constats sur 7 comptes](screenshots/dormant-accounts-table.png)

Quatre signaux, un par ligne de résultat (un compte peut en cumuler plusieurs) :

| Signal | Condition |
|---|---|
| **Leaver encore actif** | le référentiel dit que la personne est partie, mais le compte est activé ou garde des accès |
| **Désactivé avec accès** | compte désactivé toujours membre d'un ou plusieurs rôles |
| **Orphelin** | compte absent du référentiel RH, activé ou avec des accès |
| **Dormant** | compte activé sans connexion depuis `-DormantDays` jours (90 par défaut), ou jamais connecté depuis sa création s'il a plus de `-DormantDays` jours |

La gravité est **Élevée** si un rôle détenu contient `-PrivilegeKeyword` (`Admin` par défaut),
**Moyenne** si le compte a au moins un accès applicatif, **Faible** sinon. Les comptes intégrés
(`Type=Builtin` : Administrateur, Invité, krbtgt) sont ignorés. Sans `-ReferentialCsv`, seuls
« Désactivé avec accès » et « Dormant » sont produits.

⚠️ `lastLogonTimestamp` est répliqué avec un décalage pouvant atteindre environ 14 jours : n'utilisez
que des seuils de plusieurs dizaines de jours. Ce sont des **candidats à vérifier avec le
propriétaire du compte**, pas des confirmations.

### 📋 3. Génération d'une campagne de recertification

```powershell
.\New-CertificationCampaign.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -AppCriticalityJson .\app-criticality.json `
    -AppOwnersJson .\app-owners.json -SoDViolationsCsv .\SoD_Violations.csv -DormantAccountsCsv .\Dormant_Accounts.csv `
    -OutputCsv .\CertificationCampaign.csv
```

Produit un CSV (ouvrable dans Excel/LibreOffice) avec une ligne par personne + accès et les
colonnes à remplir par le reviewer : `Decision` (`Approve` ou `Revoke`), `DecidedOn` (date de la
décision) et `Comment`.

**Qui revoit.** Avec `-AppOwnersJson`, le reviewer est attribué d'office : le propriétaire de
l'application ([`app-owners.json`](app-owners.json), donnée déclarée, personnes du lab expérimental).
**Personne ne revoit ses propres accès** : si le propriétaire est le titulaire, la ligne passe à son
suppléant et si le suppléant l'est aussi, au comité des accès. La colonne `ReviewerRole` dit
lequel a été retenu.

**Avec quel contexte.** Avec `-SoDViolationsCsv` et `-DormantAccountsCsv`, chaque ligne porte ce qu'il
faut savoir pour décider, au lieu de tout approuver par défaut :

| Colonne | Contenu |
|---|---|
| `RiskFlags` | cumul SoD (niveau, règle, état de la dérogation), compte orphelin, leaver encore actif, désactivé avec accès, dormant, rôle à privilèges |
| `RiskScore` | criticité de l'application (1 à 3) + cumul SoD (validé sans dérogation : 3 à 5 selon le niveau ; à valider : 2 ; sous dérogation active : 1) + compte à risque (1 à 4 selon la gravité) + rôle à privilèges (2) |
| `Priority` | Haute (6 et plus : par exemple un leaver encore actif sur une application Très élevé), Moyenne (4 ou 5), Basse |
| `Recommendation` | l'action que les faits dictent : révoquer (compte orphelin, leaver, désactivé), révoquer l'un des deux rôles d'un cumul, justifier, maintenir sous dérogation |

La campagne est triée par reviewer, puis par score décroissant : chacun voit d'abord ses lignes les
plus risquées. `-PreviousCampaignCsv` reprend les décisions d'une campagne précédente (même personne,
application et rôle), par exemple pour régénérer une campagne en cours sans perdre ce qui est décidé.

Avec `-AppCriticalityJson`, chaque ligne indique la criticité de l'application et la fréquence de
revue qui en découle : **semestrielle** pour les applications Très élevé et Élevé, **annuelle** pour
les applications Non sensible. `-Criticality` génère une campagne ciblée, par exemple la campagne
semestrielle :

```powershell
.\New-CertificationCampaign.ps1 -AuditCsv .\sample-data\LDAP_Applications_Roles_Audit.csv -AppCriticalityJson .\app-criticality.json -Criticality 'Très élevé','Élevé'
```

### 📥 4. Traitement de la campagne remplie

```powershell
.\Complete-CertificationCampaign.ps1 -CampaignCsv .\CertificationCampaign.csv -AppOwnersJson .\app-owners.json `
    -SoDViolationsCsv .\SoD_Violations.csv -ClosedOn 2026-11-28 -ReviewDeadline 2026-11-28
```

Lit les colonnes `Decision` (insensible à la casse) et `DecidedOn` et produit quatre fichiers.

**1. Révocations** ([`Remediation_Actions.csv`](Remediation_Actions.csv)). Chaque révocation reçoit
une **échéance**, comptée depuis la clôture de la campagne (`-ClosedOn`, aujourd'hui par défaut) :
**15 jours** pour une application Très élevé ou un rôle à privilèges (`-PrivilegedRolePattern`,
`Admin` par défaut), **30 jours** sinon. La criticité est lue dans la campagne, ou dans
`-AppCriticalityJson` pour une campagne générée sans elle.

**2. Qualité de la revue** ([`Review_Quality.csv`](Review_Quality.csv)). Une revue de façade se
repère dans les décisions :

| Constat | Ce qui le déclenche |
|---|---|
| Auto-revue | le reviewer est le titulaire de l'accès |
| Décision non datée | `Decision` remplie, `DecidedOn` vide |
| Décision après l'échéance | `DecidedOn` postérieure à `-ReviewDeadline` |
| Compte à risque approuvé | `Approve` alors que la recommandation était de révoquer (orphelin, leaver actif, désactivé avec accès) |
| Cumul SoD maintenu | (avec `-SoDViolationsCsv`) cumul d'une règle validée sans dérogation active, dont un rôle est approuvé et aucun n'est révoqué |
| Approbation systématique | reviewer qui a décidé au moins `-RubberStampMinimum` lignes (5) sans aucune révocation |

**3. Lignes non traitées** ([`Untreated_Actions.csv`](Untreated_Actions.csv)). La règle de clôture dit
quoi faire d'une ligne restée sans décision à l'échéance : **révocation par défaut** pour une
application Très élevé, un rôle à privilèges ou une ligne de priorité Haute (un accès sensible non
justifié n'est pas conservé) ; **escalade** sinon : relance, puis décision par le suppléant ou le
comité des accès (colonne `EscalateTo`). Sans `-ApplyUntreatedPolicy`, ces actions sont seulement
listées (campagne en cours) ; avec, les révocations par défaut rejoignent `Remediation_Actions.csv`.

**4. Preuve d'audit** ([`Campaign_Evidence.json`](Campaign_Evidence.json)). Dates de clôture et
d'échéance, règles appliquées, compteurs, avancement de chaque reviewer et **empreinte SHA-256** de
la campagne revue et de chaque fichier produit. Une modification ultérieure de la campagne close se
voit en recalculant l'empreinte (`Get-FileHash .\CertificationCampaign.csv`).

Les six contrôles de qualité ont été vérifiés sur une copie piégée de la campagne (une auto-revue,
une décision non datée, une décision tardive, un leaver approuvé, un cumul SoD critique approuvé,
un reviewer qui approuve 5 lignes sans rien révoquer) : chacun est détecté.

### ✅ 5. Vérification des révocations dans l'annuaire (boucle fermée)

```powershell
.\Test-RemediationApplied.ps1 -AuditCsv .\sample-data\apres-remediation\Audit_ResolveNested.csv `
    -DirectAuditCsv .\sample-data\apres-remediation\Audit_Direct.csv -ExecutionLogCsv .\Remediation_Execution_Log.csv
```

Une révocation décidée, ou déclarée faite dans un ticket, n'est pas une révocation faite. Le script
compare les révocations à exécuter, le journal d'exécution
([`Remediation_Execution_Log.csv`](Remediation_Execution_Log.csv) : date, auteur, ticket) et un **audit
de l'annuaire relancé après l'exécution**, avec résolution des groupes imbriqués : la seule preuve que
l'accès a disparu.

| Statut | Signification |
|---|---|
| Vérifiée | accès absent de l'annuaire, exécution déclarée |
| Vérifiée, non tracée | accès absent, mais aucun ticket : le retrait n'a pas de trace à présenter en audit |
| Échec | exécution déclarée, accès toujours présent |
| En attente | accès présent, rien de déclaré, échéance non dépassée |
| Hors délai | accès présent, échéance dépassée |

Avec l'audit des membres directs (`-DirectAuditCsv`), un accès encore présent est qualifié de direct ou
d'**indirect** : un accès obtenu par un groupe imbriqué ne disparaît pas en retirant la personne du
groupe de l'application.

Les 4 révocations exécutées sur le contrôleur de domaine du lab. La dernière vise `Cecile Durand`, qui
n'est pas membre directe du groupe : Windows Server l'accepte sans erreur, rien ne signale à
l'opérateur que l'accès est resté.

![Révocations exécutées sur le contrôleur de domaine](screenshots/remediation-execution-dc.png)

**Première vérification**, sur l'annuaire audité à nouveau
([`passe-1/`](sample-data/apres-remediation/passe-1)) :

```
=== Vérification des révocations au 2026-11-28 : 15 -> Remediation_Verification.csv ===
  Vérifiée               3
      David Fabre / Paiements-Validateur
      Elodie Loiseau / Tresorerie-BackOffice
      Hugo Guerin / CRM-Lecture
  En attente            11
  Échec                  1
      Cecile Durand / CoreBanking-Admin : Accès par un groupe imbriqué (G-ROLE-COREBANKING-ADMIN) : retirer la personne de ce groupe, pas du groupe de l'application.
```

**Correction**, comme indiqué par le contrôle : `Cecile Durand` est retirée du groupe imbriqué
`G-ROLE-COREBANKING-ADMIN` (ticket `REM-2026-005`), sans toucher aux autres membres de ce groupe.
**Seconde vérification**, sur un nouvel audit de l'annuaire :

```
=== Vérification des révocations au 2026-11-28 : 15 -> Remediation_Verification.csv ===
  Vérifiée               4
      Cecile Durand / CoreBanking-Admin
      David Fabre / Paiements-Validateur
      Elodie Loiseau / Tresorerie-BackOffice
      Hugo Guerin / CRM-Lecture
  En attente            11
```

L'autre détenteur de l'accès par ce groupe (`adm-cbonnin`) le garde : seul le retrait demandé a été
fait.

### 🔔 6. Relances d'une campagne en cours

```powershell
.\New-ReviewReminders.ps1 -CampaignCsv .\campagne-2\CertificationCampaign.csv -Deadline 2026-12-28 -AppOwnersJson .\app-owners.json -OutputFolder .\campagne-2\relances
```

Prépare ce qu'il faut transmettre à chaque reviewer qui a encore des lignes à
décider : ses lignes triées par risque (`<reviewer>.csv`) et le message (`<reviewer>.txt`), prêt
pour la messagerie ou l'outil de tickets. Avec `-Send`, le message part par SMTP, avec les lignes en pièce
jointe ; les adresses viennent d'`app-owners.json`, régénéré depuis la CMDB ([`cmdb-lab/`](cmdb-lab), boîte de
test MailHog : aucun courrier ne sort du poste). Le niveau dépend des jours restants avant l'échéance :
**lancement** (plus de 7 jours), **rappel** (7 jours ou moins), **dernier rappel** (2 jours ou moins),
**escalade** (échéance dépassée). L'escalade met en copie le suppléant de chaque application, ou le
comité des accès si le suppléant est lui-même titulaire d'une des lignes : personne ne reçoit à
décider ses propres accès. Un reviewer à jour ne reçoit rien.

### 🔁 7. Revue au fil de l'eau : micro-certification des movers

```powershell
.\New-MoverMicroCertification.ps1 -JmlReportCsv ..\IAM-JML-Lifecycle\sample-data\JML_Run_Report_Mover_Revue.csv
```

La campagne périodique laisse plusieurs mois à un accès qui ne correspond plus au poste. Le cycle JML
([IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle)) signale, à chaque mouvement
interne, les accès qui survivent au mouvement sans être prévus pour le nouveau département
(`UnjustifiedGroups`, « À revoir »). Chacun devient une ligne de **micro-campagne**, avec les mêmes
règles que la campagne (reviewer sans auto-revue, risque, priorité), un déclencheur (`Trigger`), la
date de l'évènement RH et une **échéance à 5 jours** (`-DueDays`). La recommandation part de la raison
du mouvement (« Révoquer, sauf justification : accès non prévu pour… »), complétée des faits relevés
avant le mouvement. La micro-campagne se traite ensuite avec `Complete-CertificationCampaign.ps1`.
### 🧊 8. Sceller une campagne close

Une campagne close est une preuve d'audit : ses décisions, ses règles et ses chiffres ne doivent plus
changer. Le scellement fige l'empreinte SHA-256 de chaque fichier du dossier de campagne.

```powershell
.\Seal-Campaign.ps1 -CampaignFolder .\campagne-2     # écrit campagne-2\SEAL.json (une seule fois)
.\Test-CampaignSeal.ps1 -CampaignFolder .\campagne-2 # signale tout fichier modifié, retiré ou ajouté
```

- `SEAL.json` contient les empreintes, les décomptes (lignes, approuvées, révoquées, non traitées),
  une empreinte propre aux règles copiées dans `regles/`, la date, l'opérateur et le commit Git.
- Les fins de ligne ne comptent pas : la même campagne garde la même empreinte sous Windows ou ailleurs.
- Une campagne déjà scellée est refusée : le scellement ne s'écrase pas. Une correction après clôture
  passe par un nouveau fichier daté (additif), jamais par la modification d'un fichier scellé.
- Le scellement est une décision : il se lance à la main, après la clôture et la vérification.
- Les tests vérifient toute campagne scellée du dépôt : si un de ses fichiers change, la CI échoue.
### 🆕 9. Ouvrir la campagne suivante et garder la série de mesures

Une campagne par mois. `New-Campaign.ps1` crée `campagne-N/` avec **sa propre copie des règles** (`regles/`) et enchaîne les
scripts existants en lisant cette copie : une règle validée plus tard s'applique à la campagne suivante, jamais à celle-ci.
Aucune écriture dans l'annuaire et un dossier existant n'est jamais écrasé.

```powershell
.\New-Releve.ps1                                   # relevé daté de l'annuaire (lecture seule)
.\New-Campaign.ps1 -Numero 3 -AsOf 2027-01-05      # campagne-3 : feuille, cumuls SoD, règles copiées, LISEZ-MOI
# ... la campagne se déroule, puis : clôture, vérification, scellement (section 8)
.\Add-CampaignMetrics.ps1 -CampaignFolder .\campagne-3 -AsOf 2027-01-31 -Annotation 'nouvelle application'
```

- `regles/LISEZ-MOI.md` garde la date, l'audit lu et l'empreinte SHA-256 de chaque règle copiée.
- [`mesures/Campaign_Metrics.csv`](mesures/Campaign_Metrics.csv) : **une ligne par campagne**, écrite à la clôture et jamais recalculée
  (lignes, décisions, taux de traitement, score de risque, priorités, cumuls SoD, comptes dormants, applications, empreinte du
  scellement, annotation). Un mois de plus, un point de plus : aucun point ancien ne bouge. Une campagne déjà présente est refusée.
- La série contient pour l'instant la campagne 1 (audit d'origine, non scellée) et la campagne 2 (close et scellée le 19/12/2026).

### 🏗️ 10. Intégrer une nouvelle application du lab

Chaque mois, le lab peut accueillir une application de plus, pour que la campagne s'élargisse sans rien réécrire.
`New-LabApplication.ps1` crée l'OU et les rôles dans l'annuaire du lab et inscrit la fiche à la CMDB (propriétaire,
suppléant, critères métier) : sans fiche, l'application n'entre pas dans la campagne.

```powershell
# aperçu : rien n'est créé, ni dans l'annuaire ni dans la CMDB
.\New-LabApplication.ps1 -Application Fidelite -Description 'Programme de fidélité' `
    -OwnerLogin slopes -OwnerName 'Sabrina Lopes' -BackupLogin droy -BackupName 'Damien Roy'
# création : compte demandé à l'écran, puis confirmation écrite « CREER Fidelite »
.\New-LabApplication.ps1 ... -Members 'jdupont:Lecture' -Apply
.\Sync-FromCmdb.ps1; .\New-Releve.ps1; .\New-Campaign.ps1 -Numero 4 -AsOf 2027-02-08
```

- **Garde-fous** : lab expérimental uniquement (contrôleur `*.society.local`), confirmation écrite, propriétaire, suppléant et membres vérifiés
  avant la première écriture, nom déjà inscrit refusé, objets existants laissés tels quels, rien supprimé.
- Chaque création est consignée dans `releves/Application_Creation_Log.csv` ; la fiche CMDB est ajoutée en dernier.
- Lancé en écriture sur le contrôleur du lab le 20/12/2026 pour créer `HealthSide` par anticipation (OU, trois groupes, fiche CMDB : journal `releves/Application_Creation_Log.csv`) : l'application entre dans la campagne de janvier 2027 (campagne 3). Les tests, eux, utilisent un annuaire factice.

## 📊 Exemple de bout en bout

Les données d'exemple ([`sample-data/`](sample-data)) sont un audit réel du **lab Active Directory
enrichi** décrit dans [LDAP-App-Role-Audit](https://github.com/Anne-LaureS/LDAP-App-Role-Audit) et
[IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle) : 21 applications au 19/12/2026 (22 avec HealthSide, créée par anticipation le 20/12/2026 pour la campagne de janvier 2027), 88 lignes
d'audit, 67 rôles, 92 personnes. L'audit a été produit avec `-ResolveNested`, qui remplace les groupes
imbriqués par les personnes qu'ils contiennent ; sans cette option, les accès obtenus via un profil
`G-ROLE-*` ne seraient pas vus. Les règles SoD sont dans [`sod-rules.json`](sod-rules.json) (19 règles :
17 validées, dont 3 du lab initial, 9 bancaires et 5 validées le 19/12/2026 (KYC, IAM x2, ERP, ITSM) et 2 « À valider » proposées par
`Find-CandidateSoDRules.ps1`). L'application `IAM-Portail` et les rôles `ERP-ModificationTiers`,
`ITSM-Deploiement` et `ITSM-ApprobateurChangement` ont été ajoutés au lab pour que les archétypes A2, A3,
A5 et A7 aient un exemple réel. Les anomalies attendues sont listées dans
[`Lab_ANOMALIES.md`](https://github.com/Anne-LaureS/IAM-JML-Lifecycle/blob/main/sample-data/Lab_ANOMALIES.md).

Sortie réelle obtenue en exécutant les 4 scripts à la suite :

| Étape | Sortie |
|---|---|
| [`Find-CrossAppAdminOverlap.ps1`](Find-CrossAppAdminOverlap.ps1) | [`Candidate_SoD_Rules_Evidence.csv`](Candidate_SoD_Rules_Evidence.csv), 4 candidats parmi 23 personnes ayant un rôle Admin : `lrousseau` (CRM + SIRH), `Enzo Riou` (CoreBanking + DevOps), `Fabien Guillot` (Monetique + Risques), `Nicolas Aubert` (ITSM + SecOps). Ne détecte que les cumuls Admin + Admin : les cumuls asymétriques (Admin + accès simple) restent à écrire à la main dans `sod-rules.json` |
| [`Find-CandidateSoDRules.ps1`](Find-CandidateSoDRules.ps1) | [`Candidate_SoD_Rules_Archetypes_Evidence.csv`](Candidate_SoD_Rules_Archetypes_Evidence.csv), **20 paires candidates** par familles de rôles (17 avec les seuls mots-clés). Les 10 paires du catalogue sont retrouvées, dont les 7 au statut « À valider » ; parmi elles, une paire par archétype ajouté : A2 (`IAM-Provisioning` + `IAM-ApprobateurAcces`), A3 (`ERP-ModificationTiers` + `ERP-Approbateur`), A5 (`ITSM-Deploiement` + `ITSM-ApprobateurChangement`), A7 (`IAM-CreationComptes` + `IAM-ApprobateurAcces`). Les 10 autres sont toutes de type N2 (administrer et exécuter dans la même application, par exemple `Credit-Admin` + `Credit-Analyste`) et ne concernent encore personne |
| [`Find-SoDViolations.ps1`](Find-SoDViolations.ps1) | [`SoD_Violations.csv`](SoD_Violations.csv), **21 violations** pour 20 personnes (10 Critique, 11 Élevé), au 2026-11-28. 19 relèvent des règles validées et ont une échéance, dont 11 issues des règles bancaires et 5 validées le 19/12/2026 (`Sofia Brunet`, `Lucie Gaillard`, `Zoe Petit`, `Gaspard Fleury`, `Mehdi Kaci`) : Paiements initiateur + validateur (`David Fabre`, `Bastien Henry`), Crédit analyste + décisionnaire (`Maxime Chevalier`), Trésorerie front + back office (`Elodie Loiseau`), Admin Coeur bancaire + validateur Paiements (`Bastien Henry`, `Cecile Durand`), etc. `Cecile Durand` n'a cet accès Admin que **par un groupe imbriqué** : elle n'apparaît pas sans `-ResolveNested`. 2 relèvent des règles « À valider » et sont remontées sans échéance : `Fabien Guillot` (Risques) et `Lucas Baron` (SecOps). Dérogations d'exemple : celle de `Nicolas Aubert` est active (échéance reportée au 2027-04-30), celle d'`Enzo Riou` est expirée, celle de `Bastien Henry` est non recevable (règle Critique) |
| [`Find-AlibiRoles.ps1`](Find-AlibiRoles.ps1) | [`Alibi_Roles_Candidates.csv`](Alibi_Roles_Candidates.csv), **26 candidats** : 2 rôles vides (`Credit-Legacy-Admin`, `PAM-Privileged-Test`) et 24 quasi-vides à 1 membre, essentiellement des rôles Admin tenus par un seul administrateur, à arbitrer en revue plutôt qu'à supprimer (dont `IAM-CreationComptes` et `ERP-ModificationTiers`, tout juste créés) |
| [`Find-DormantAccounts.ps1`](Find-DormantAccounts.ps1) | [`Dormant_Accounts.csv`](Dormant_Accounts.csv), **8 constats sur 7 comptes** (101 comptes examinés, référentiel RH simulé de 97 lignes) : 4 orphelins (`legacy-admin`, `old-user01`, `old-user02`, `test-user`), 2 leavers encore actifs (`former-employee`, `stagiaire-2023`), 1 compte désactivé avec accès (`old-user01`) et 1 dormant réel (un compte personnel de l'annuaire, 148 jours sans connexion). Les 3 leavers traités par JML (désactivés, sans groupe) ne ressortent pas : c'est le bon comportement |
| [`New-CertificationCampaign.ps1`](New-CertificationCampaign.ps1) | [`CertificationCampaign.csv`](CertificationCampaign.csv), **177 lignes** à revoir (1 par personne/accès, 92 personnes) : 96 sur des applications Très élevé, 77 Élevé, 4 Non sensible (revue annuelle). La campagne semestrielle (`-Criticality 'Très élevé','Élevé'`) en compte 173. **39 reviewers** : 148 lignes vont au propriétaire, 29 à son suppléant parce que le propriétaire est lui-même le titulaire (par exemple `Nicolas Aubert`, propriétaire d'ITSM, dont les accès ITSM sont revus par `Pauline Renard`). **44 lignes de priorité Haute** (cumuls SoD sans dérogation, comptes orphelins ou leavers, rôles Admin sur une application Très élevé), 18 Moyenne, 115 Basse ; 62 lignes portent une recommandation. Seules les lignes liées aux violations SoD et à un mover mal traité (`Hugo Guerin`) sont décidées ici, à titre d'exemple : 29 décisions, datées du jour où elles ont été prises (15 et 24/09/2026), reprises avec `-PreviousCampaignCsv` |
| [`Complete-CertificationCampaign.ps1`](Complete-CertificationCampaign.ps1) | [`Remediation_Actions.csv`](Remediation_Actions.csv), **15 révocations** (14 approuvés, 148 non traités), campagne close le 2026-11-28 : 12 à traiter sous 15 jours (application Très élevé ou rôle Admin), 3 sous 30 jours. [`Review_Quality.csv`](Review_Quality.csv) : **aucun constat** sur les 29 décisions (aucune auto-revue, toutes datées avant l'échéance, aucun cumul validé maintenu sans dérogation). [`Untreated_Actions.csv`](Untreated_Actions.csv) : à la clôture, les 148 lignes non traitées donneraient **88 révocations par défaut** (79 sur une application Très élevé, 9 rôles à privilèges) et **60 escalades** ; la règle n'est pas appliquée ici, la campagne d'exemple n'ayant pas de vrais reviewers. [`Campaign_Evidence.json`](Campaign_Evidence.json) : empreintes SHA-256 et avancement par reviewer (par exemple `Olivier Bourgeois`, propriétaire de CoreBanking : 30 lignes, 4 décidées, 2 lignes Haute restantes) |
| [`Test-RemediationApplied.ps1`](Test-RemediationApplied.ps1) | [`Remediation_Verification.csv`](Remediation_Verification.csv), 4 des 15 révocations ont été exécutées sur le contrôleur de domaine du lab le 2026-11-28 (tickets `REM-2026-001` à `004`), puis l'annuaire a été audité à nouveau ([`sample-data/apres-remediation/`](sample-data/apres-remediation)). Première vérification : **3 vérifiées** (`David Fabre`, `Elodie Loiseau`, `Hugo Guerin` : accès disparus), **1 échec** : `Cecile Durand` a été retirée du groupe `CoreBanking-Admin`, la commande n'a signalé aucune erreur et le ticket a été clos, mais elle n'en était pas membre directe ; son accès passait par `G-ROLE-COREBANKING-ADMIN`. Après correction dans ce groupe (ticket `REM-2026-005`), seconde vérification : **4 vérifiées**, aucun échec. **11 en attente**, dans le délai (échéances du 13 et du 28/12/2026). Depuis ces retraits, l'annuaire du lab n'est plus celui de [`sample-data/LDAP_Applications_Roles_Audit.csv`](sample-data/LDAP_Applications_Roles_Audit.csv) : les autres sorties de ce tableau restent calculées sur l'audit d'origine, l'audit d'après exécution est rangé à part |
| [`New-ReviewReminders.ps1`](New-ReviewReminders.ps1) | [`campagne-2/relances/`](campagne-2/relances), seconde campagne ouverte le 2026-11-28, échéance le 2026-12-28 : **39 relances de lancement, envoyées** à la boîte de test MailHog (une par reviewer, lignes en pièce jointe), 173 lignes dont 38 de priorité Haute. Les plus chargés : `Olivier Bourgeois` (CoreBanking, 29 lignes dont 5 Haute) et `Marion Riviere` (Paiements-SEPA, 11 dont 5 Haute). Testé aussi au 04/01/2027 (escalade) : la ligne de `Jules Barre` part au comité, pas à `Jules Barre`, suppléant de Paiements-SEPA |
| [`New-MoverMicroCertification.ps1`](New-MoverMicroCertification.ps1) | [`micro-certifications/MoverMicroCertification_2026-11-28.csv`](micro-certifications/MoverMicroCertification_2026-11-28.csv), 2 mouvements simulés sur l'annuaire du lab (`Invoke-JMLBatch.ps1 -WhatIf`, aucune modification) : `Maxime Chevalier` (Crédit vers Risques) garderait `Credit-Decisionnaire`, revu par `Nicolas Perrin` puisque Maxime Chevalier est lui-même propriétaire de Credit ; `Julie Masson` (Agences vers Back-Office) garderait `KYC-Validateur`, en cumul avec `CoreBanking-Operateur`, qu'elle a déjà et que le Back-Office justifie. **2 lignes de priorité Haute, à décider sous 5 jours** au lieu d'attendre la prochaine campagne |

**Deux campagnes successives.** La seconde campagne ([`campagne-2/`](campagne-2)) est générée sur
l'annuaire audité après les révocations ([`sample-data/apres-remediation/`](sample-data/apres-remediation)),
avec les mêmes règles :

| Indicateur | Campagne 1 (audit d'origine) | Campagne 2 (après révocations) |
|---|---|---|
| Lignes à revoir | 177 | 173 |
| Violations SoD | 21 (10 Critique) | 18 (7 Critique) |
| Lignes de priorité Haute | 44 | 38 |
| Lignes avec une recommandation | 62 | 56 |
| Reviewers | 39 | 39 |

Les 4 lignes et les 3 violations Critique en moins sont exactement les révocations vérifiées : les
cumuls Paiements de `David Fabre`, Trésorerie d'`Elodie Loiseau` et Admin Coeur bancaire +
validateur Paiements de `Cecile Durand` et l'ancien accès CRM de `Hugo Guerin`. C'est le début d'un historique et la campagne 2 a été menée à son terme.

**Campagne 2 menée à son terme (19/12/2026).** Les décisions ont été saisies dans le cockpit PilotIAM (le responsable de
l'application décide, l'équipe IAM approuve), puis la campagne a été close et scellée : 173 lignes, 37 approuvées, 6 révocations
décidées, 130 non traitées (91 révocations par défaut, échues à 15 ou 30 jours et 39 escalades). Cinq cumuls SoD ont été levés
par une révocation (`Bastien Henry`, `Maxime Chevalier`, `Lucie Gaillard`, `Julie Masson`, `Zoe Petit`) ; huit cumuls maintenus par
approbation ressortent dans `campagne-2/cloture/Review_Quality.csv`. Les six retraits du jour (`REM-2026-084` à `089`) sont vérifiés
par le relevé du soir (`releves/2026-12-19-2`). Le dossier est scellé par `campagne-2/SEAL.json` (92 fichiers).

**Ce que la campagne 2 a changé, lu dans les tableaux de bord.** L'état « Au départ » (relevé du 16/12/2026, avant les
corrections) n'est jamais écrasé ; la colonne « Aujourd'hui » est le relevé du 19/12/2026, après la campagne 2.

| Sur 92 identités ([AccessRisk](https://anne-laures.github.io/IAM-Governance-Roadmap/accessrisk/)) | Au départ (16/12) | Aujourd'hui (19/12) |
|---|---|---|
| Critiques | 4 | **0** |
| Élevées | 5 | **0** |
| Modérées | 19 | **8** |
| Faibles | 64 | 84 |
| Révocations hors délai | 9 | **0** |
| Cumuls SoD encore présents | 21 (audit du 28/11) | **3** (0 Critique), 18 levés |

Les 18 cumuls de `campagne-2/SoD_Violations.csv` sont l'état figé au lancement ; les tableaux de bord recomptent les cumuls
sur le dernier relevé de l'annuaire (`Find-SoDViolations.ps1` sur `releves/2026-12-19-2`) : il en reste 3 (`Fabien Guillot`,
`Lucas Baron`, `Mehdi Kaci`), restent à traiter à la campagne suivante. Les KPI du programme suivent la même règle (dernière campagne,
dernier relevé) et une commande, `Update-Dashboards.ps1` dans [IAM-Governance-Roadmap](https://github.com/Anne-LaureS/IAM-Governance-Roadmap),
les met à jour ; un test de fraîcheur fait échouer la CI si ces chiffres sont périmés.

Le **référentiel RH** ([`HR_Referential.csv`](sample-data/HR_Referential.csv), 97 comptes) est
reconstruit par `Build-HrReferential.ps1` à partir d'un état de base (24 personnes), des flux RH de
[IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle) (57 arrivées, 3 départs) et d'un
registre de 16 comptes techniques. **La source RH reste simulée pour le lab** : dans une organisation
réelle, elle vient du SIRH et de la CMDB. L'inventaire publié,
[`Accounts_Inventory.csv`](sample-data/Accounts_Inventory.csv), est une copie de l'export réel où
l'identifiant d'un compte personnel a été remplacé par un pseudonyme.

⚠️ Sur ce lab, **une seule** détection repose sur une vraie date de connexion : les comptes ont été
créés récemment et la plupart ne se sont jamais connectés, donc aucune ancienneté réelle n'est
disponible. Les comptes dormants « planifiés » (`old-user01`, `legacy-admin`...) sont trouvés par leur
absence du référentiel RH ou par leur départ, pas par leur ancienneté (un attribut Active Directory
comme `lastLogonTimestamp` n'est pas modifiable). Le seuil `-DormantDays` fonctionne mais n'est
démontré que sur ce compte.

Sur le **lab initial** (8 applications, 21 utilisateurs), la même chaîne avait donné 3 violations
SoD, 12 candidats rôles alibi, une campagne de 32 lignes et 3 révocations.

La campagne se remplit à la main dans Excel/LibreOffice (colonnes `Decision` et `DecidedOn`) avant l'étape 4. Ci-dessous, la campagne du lab enrichi filtrée sur les lignes décidées (14 `Approve`, 15 `Revoke`) ; la capture date d'avant l'attribution des reviewers et les colonnes de risque :

![Campagne de recertification filtrée sur les décisions prises](screenshots/campaign-decisions.png)

Puis le traitement de la campagne par `Complete-CertificationCampaign.ps1` : 14 approuvés, 15 à révoquer, le reste sans décision. La capture date d'avant l'ajout des rôles des archétypes A2, A3, A5 et A7 (166 accès revus, 137 non traités) ; la campagne actuelle compte 177 accès, dont 148 non traités, avec les mêmes décisions :

![Traitement de la campagne : 15 accès à révoquer](screenshots/campaign-completion.png)

**Nouveau relevé** : [`New-Releve.ps1`](New-Releve.ps1) audite l'annuaire en lecture seule, vérifie les révocations et crée le dossier daté.

**Application des retards** : [`Invoke-Revocation.ps1`](Invoke-Revocation.ps1) retire dans l'AD les accès dont la
révocation est hors délai, en simulation tant que `-Apply` n'est pas donné
([mode d'emploi](releves/README.md)).

**Compte orphelin** : [`Disable-OrphanAccount.ps1`](Disable-OrphanAccount.ps1) retire les rôles applicatifs d'un
compte que personne ne revendique et le désactive, en simulation tant que `-Apply` n'est pas donné.

**Suivi après la campagne** ([`releves/`](releves/)) : au 16/12/2026, un nouvel audit de l'annuaire montre
**9 révocations hors délai**. Elles ont été appliquées, puis les retraits encore en attente : **15 révocations
vérifiées, aucune en attente**. Ont suivi la neutralisation de cinq comptes (orphelin, personnes parties, compte de
test), le remplacement d'un privilège permanent par le juste-à-temps, puis la révocation par défaut de **61 accès jamais
revus**, vérifiés un par un. L'annuaire passe de 171 à 93 accès, puis à 87 après les six retraits de la campagne 2 (19/12/2026). Les rôles d'administration et les comptes de service
restent à traiter. Les fichiers de la campagne close ne changent pas.

## 🧪 Comparaison avec un outil IGA

<p align="center"><img src="midpoint-lab/captures/logo-midpoint.png" alt="midPoint" width="190"><br><sub>Logo : marque d'Evolveum</sub></p>

Les mêmes contrôles ont été rejoués sur une plateforme IGA, [Evolveum midPoint](midpoint-lab/README.md),
sur le même annuaire de test. À périmètre égal (appartenances directes), midPoint retrouve les mêmes
comptes orphelins, leavers encore actifs et désactivés avec accès, les mêmes appartenances (158 sur 158)
et les mêmes violations SoD (13 sur 13 avec les 12 règles validées). Les deux approches couvrent les
mêmes besoins ; elles diffèrent par la méthode : fichiers CSV et liste de révocations à exécuter pour les
scripts, journal d'audit et révocation appliquée par l'outil pour midPoint.

![midPoint connecté à l'annuaire et au référentiel RH](midpoint-lab/captures/57-trois-ressources.png)

Dans midPoint, les règles de [`sod-rules.json`](sod-rules.json) deviennent des **règles d'exclusion
natives** ([`Set-MidpointSoDPolicies.ps1`](midpoint-lab/Set-MidpointSoDPolicies.ps1)) : les cumuls existants
sont détectés et toute nouvelle demande qui créerait un cumul est **soumise à approbation** au lieu
d'être appliquée. Le blocage pur a été testé puis écarté, parce qu'il immobilise les comptes déjà en
violation (détail dans [`midpoint-lab/`](midpoint-lab/README.md), section « Séparation des tâches »).

![Demande de cumul SoD en attente d'approbation dans midPoint](midpoint-lab/captures/67-sod-approbation-en-attente.png)

Après les révocations vérifiées de la recertification, midPoint et `Find-SoDViolations.ps1` relèvent
exactement les **mêmes 18 violations** : le seul écart venait d'un accès par groupe imbriqué, retiré.

La recertification elle-même a été rejouée en **campagne de certification native** sur Paiements-SEPA
([`Set-MidpointCertification.ps1`](midpoint-lab/Set-MidpointCertification.ps1)) : la propriétaire des
rôles décide dans l'écran de revue de midPoint et à la clôture midPoint **retire lui-même le groupe dans
l'AD**, grâce à un droit d'écriture limité aux membres de ces 4 groupes. Ce que l'outil apporte (écran,
traçabilité, exécution) et ce qu'il ne fait pas tout seul (auto-revue permise, accès par groupe imbriqué
hors campagne) : [`midpoint-lab/docs/certification.md`](midpoint-lab/docs/certification.md).

La connexion à midPoint, outil classé Très élevé, passe par **Okta avec deux facteurs** (OIDC) ; le mot de
passe local ne reste qu'en accès de secours : [`midpoint-lab/docs/okta-sso.md`](midpoint-lab/docs/okta-sso.md).

<img src="midpoint-lab/captures/76-okta-connexion-midpoint.png" alt="Page de connexion Okta pour Lab - midPoint" width="360">

![Campagne de certification midPoint close : 2 révocations remédiées](midpoint-lab/captures/75-certif-campagne2-remediee.png)

Le lab, la méthode et les mesures sont dans [`midpoint-lab/`](midpoint-lab/README.md).

## 🤖 Identités non humaines

Comptes de service, comptes de test, secrets du coffre, jetons d'API et applications de service :
une identité non humaine n'a ni manager ni départ RH, rien ne la fait disparaître toute seule.
[`Get-NonHumanIdentityReview.ps1`](Get-NonHumanIdentityReview.ps1) les passe en revue selon
[`nhi-policy.json`](nhi-policy.json) et produit [`nhi/NHI_Review.csv`](nhi/NHI_Review.csv), qui est
aussi la feuille de recertification : colonnes `Decision` (Conserver, Faire tourner, Désactiver),
`Comment` et `DecidedOn`, à remplir par le reviewer.

| Source | Ce qu'elle apporte |
|---|---|
| [`nhi/Accounts_Inventory.csv`](nhi/Accounts_Inventory.csv) | annuaire relevé le 29/11/2026 (`Get-LdapAccountInventory.ps1` de LDAP-App-Role-Audit), en lecture seule avec le compte de service du JIT retiré du coffre : aucun compte d'administration nécessaire |
| [`nhi/Technical_Accounts_Register.csv`](nhi/Technical_Accounts_Register.csv) | registre des comptes techniques à la même date : type, propriétaire, privilèges établis (colonne `Privileges`) |
| `Vault_Inventory.csv` ([IAM-JIT-PAM](https://github.com/Anne-LaureS/IAM-JIT-PAM)) | comptes sous coffre et date de rotation, sans aucun secret |
| `Okta_NHI_Inventory.csv` ([Okta-SSO-Debug-Lab](https://github.com/Anne-LaureS/Okta-SSO-Debug-Lab)) | jetons d'API (rôle du compte qui les a créés, restriction réseau) et applications de service (méthode d'authentification, clés, secrets) : métadonnées seulement |
| audit des rôles, référentiel RH, criticité, comité des accès | accès applicatifs, propriétaire encore présent ou parti, sensibilité, reviewer par défaut |

Le jeu d'exemple figé (`sample-data/`, 28/11) n'est pas modifié : les trois comptes créés depuis
(`svc-jit-pam`, `adm-bastion-dc`, `svc-midpoint`) n'existent que dans le relevé `nhi/`.

| Règle (`nhi-policy.json`) | Constat |
|---|---|
| Propriétaire nominatif, présent au référentiel RH | sans propriétaire ; non nominatif (une équipe) ; propriétaire parti |
| Secret récent : mot de passe de moins de 90 jours, clé de moins de 365 jours | secret ou clé trop ancien |
| Compte de service : secret sous coffre | secret hors coffre |
| Usage | jamais utilisé ; inutilisé depuis plus de 90 jours |
| Pas de compte de test actif | compte de test actif |
| Déclaration au registre (tout compte `svc-*` est contrôlé) | absent du registre |
| Jeton Okta : rôle minimal, restreint à une zone réseau | droits d'un super administrateur ; utilisable de partout |
| Application de service Okta : authentification par clé (`private_key_jwt`) | secret client ; plusieurs clés actives |

**Niveau de risque.** Élevé quand l'identité est sensible (privilèges établis, rôle d'administration,
accès à une application Très élevé, jeton de super administrateur) et a au moins un constat, ou
quand elle n'a pas de propriétaire ; Moyen pour tout autre constat. **Reviewer :** le propriétaire
s'il est une personne présente, sinon le comité des accès.

**1. Revue initiale** : 11 identités, 6 à risque élevé, 3 moyen, 2 conformes. Les décisions des
reviewers sont consignées dans la feuille remplie [`nhi/NHI_Certification_2026-11-29.csv`](nhi/NHI_Certification_2026-11-29.csv) :

| Identité | Type | Constats | Risque | Décision |
|---|---|---|---|---|
| `iam-debug-m2m` | Application de service Okta | Sans propriétaire ; Absent du registre des comptes techniques | **Élevé** | Conserver |
| `svc-backup` | Compte de service de l'annuaire | Propriétaire non nominatif (« IT ») ; Secret hors coffre ; Jamais utilisé | **Élevé** | Conserver |
| `svc-batch-sepa` | Compte de service de l'annuaire | Propriétaire non nominatif (« IT ») ; Secret hors coffre ; Jamais utilisé | **Élevé** | Conserver |
| `svc-deploy` | Compte de service de l'annuaire | Propriétaire non nominatif (« IT ») ; Secret hors coffre ; Jamais utilisé | **Élevé** | Conserver |
| `svc-midpoint` | Compte de service de l'annuaire | Secret hors coffre | **Élevé** | Faire tourner |
| `iam-lab-nhi-inventaire` | Jeton d'API Okta | Sans propriétaire ; Jeton avec les droits d'un super administrateur (SUPER_ADMIN) ; Utilisable depuis n'importe quel réseau (ANYWHERE) ; Absent du registre des comptes techniques | **Élevé** | Désactiver |
| `svc-monitoring` | Compte de service de l'annuaire | Propriétaire non nominatif (« IT ») ; Secret hors coffre ; Jamais utilisé | **Moyen** | Conserver |
| `btest` | Compte de test de l'annuaire | Propriétaire non nominatif (« IT ») ; Compte de test actif | **Moyen** | Désactiver |
| `svc-vault-test` | Compte de test de l'annuaire | Propriétaire non nominatif (« IT ») ; Compte de test actif ; Jamais utilisé | **Moyen** | Désactiver |
| `adm-bastion-dc` | Compte de service de l'annuaire | - | **Conforme** | Conserver |
| `svc-jit-pam` | Compte de service de l'annuaire | - | **Conforme** | Conserver |

Ce que la revue faisait ressortir : `svc-batch-sepa` pouvait initier des virements sur une application
Très élevé sans propriétaire nominatif, avec un secret hors coffre ; `svc-midpoint` écrivait dans
l'annuaire avec un secret connu de midPoint seul ; l'application de service de la CI Okta, bien
configurée, n'avait personne pour en répondre ; le jeton d'inventaire Okta agissait avec les droits
d'un super administrateur.

**2. Remédiation** ([`nhi/NHI_Remediation_Log.csv`](nhi/NHI_Remediation_Log.csv)) :

| Décision | Action |
|---|---|
| Conserver `svc-backup`, `svc-batch-sepa`, `svc-deploy`, `svc-monitoring` | propriétaire nominatif au registre (propriétaire de l'application à laquelle le compte accède) ; secret mis sous coffre, mot de passe aléatoire de 20 caractères posé par `Rotate-VaultSecret.ps1` |
| Faire tourner `svc-midpoint` | rotation coordonnée ([`midpoint-lab/Rotate-MidpointServiceAccount.ps1`](midpoint-lab/Rotate-MidpointServiceAccount.ps1)) : nouveau mot de passe dans l'annuaire et le coffre, puis dans la ressource midPoint « AD society » par l'API, puis test de connexion de la ressource : `success`. Sans la mise à jour de midPoint, la synchronisation se serait arrêtée |
| Conserver `iam-debug-m2m` | déclarée au registre, propriétaire Lucas Baron |
| Désactiver `btest`, `svc-vault-test` | comptes désactivés, motif dans la description ; suppression après la quarantaine |
| Désactiver `iam-lab-nhi-inventaire` | jeton révoqué dans la console Okta, remplacé par l'application de service OAuth 2.0 `iam-lab-lecture` ([api-oauth](https://github.com/Anne-LaureS/Okta-SSO-Debug-Lab/tree/main/api-oauth)) : 4 autorisations en lecture, rôle Read-Only Administrator, clé privée au coffre, jeton d'une heure ; déclarée au registre, propriétaire Lucas Baron |

**3. Après remédiation** ([`nhi/NHI_Review.csv`](nhi/NHI_Review.csv), annuaire, coffre et Okta relevés de nouveau) :

| | Avant | Après |
|---|---|---|
| Identités revues | 11 | 13 |
| Conformes | 2 | **7** |
| Désactivées (à supprimer après la quarantaine) | 0 | 2 |
| Risque élevé | 6 | 3 |
| Risque moyen | 3 | 1 |

Le jeton SSWS a disparu de l'inventaire Okta, relevé par l'application de service qui le remplace :
`iam-lab-lecture` entre dans la revue, conforme (propriétaire, déclarée, `private_key_jwt`, une clé). `wazuh-okta-logs`,
l'application de service du collecteur du journal Okta pour Wazuh ([Kubernetes-Kind-HA-Lab](https://github.com/Anne-LaureS/Kubernetes-Kind-HA-Lab)),
y entre aussi, conforme : une identité par usage, `okta.logs.read` seulement. Enfin `iam-jml-provisioning`, la
synchronisation JML vers Okta ([IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle)), seule à écrire :
rôle personnalisé limité aux groupes des départements, sans suppression ni réinitialisation. Plus aucun jeton d'API SSWS.
Ce qui reste, assumé : les quatre comptes de service conservés n'ont jamais servi ; la décision de les
garder fait persister ce constat jusqu'à leur premier usage, que la prochaine revue vérifiera.

```powershell
.\Get-NonHumanIdentityReview.ps1 -AsOf 2026-11-29
```

![Revue initiale en console : 11 identités, 6 à risque élevé, 3 moyen, 2 conformes](screenshots/nhi-review-console.png)

Après remédiation, dans le [dashboard des KPI du programme](https://anne-laures.github.io/IAM-Governance-Roadmap/kpi.html) (carte « Comptes à privilèges ») :

<img src="screenshots/nhi-dashboard.png" alt="KPI du programme après remédiation : 7 identités conformes sur 13, 2 désactivées, 4 à traiter avec leur propriétaire" width="520">

## ✅ Tests

Chaque push et chaque pull request lancent les tests ([`tests/`](tests/), Pester) sous **Windows
PowerShell 5.1 et sous PowerShell 7** : les deux versions diffèrent sur des points qui changent un
résultat (tableau d'un seul élément, fichier JSON sans BOM, tri des chaînes) et les scripts doivent
donner le même dans les deux.

| Fichier | Ce qu'il vérifie |
|---|---|
| [`Rules.Tests.ps1`](tests/Rules.Tests.ps1) | Les règles décrites dans ce README, une par une, sur un petit annuaire expérimental où chaque cas figure exactement une fois : niveaux de criticité, échéances SoD (Critique 1 jour, Élevé 5 jours ou fin de dérogation, Modéré sur une application Très élevé 15 jours, règle « À valider » sans échéance), dérogation non recevable sur une règle Critique, conservation de la date de détection avec `-Cumulate`, choix du reviewer (propriétaire, suppléant, comité), score et priorité, délais de révocation (15 ou 30 jours), lignes non traitées, empreinte de la campagne dans la preuve d'audit |
| [`Nhi.Tests.ps1`](tests/Nhi.Tests.ps1) | Chaque règle de `nhi-policy.json` sur un jeu expérimental : propriétaire conforme, équipe, parti, absent ; compte de service non déclaré ; secret ancien, hors coffre ; jamais utilisé, inutilisé ; compte de test actif ; sensibilité (accès Très élevé, privilèges établis) et niveau de risque ; jetons Okta (super administrateur, réseau) et applications de service (secret client, clés multiples, clé ancienne) ; humains exclus ; tri et colonnes de décision |
| [`Regression.Tests.ps1`](tests/Regression.Tests.ps1) | La chaîne complète rejouée sur les données d'exemple : chaque fichier versionné (violations SoD, rôles alibi, comptes dormants, campagne, révocations, preuve d'audit) en est exactement le résultat. Ces fichiers alimentent le [dashboard des KPI du programme](https://anne-laures.github.io/IAM-Governance-Roadmap/kpi.html) : un changement de comportement est vu avant que les chiffres publiés ne divergent |
| [`Revocation.Tests.ps1`](tests/Revocation.Tests.ps1) | `Invoke-Revocation.ps1` sur un annuaire factice : rien sans `-Apply`, seules les lignes hors délai, aucun choix entre homonymes ; `Disable-OrphanAccount.ps1` : seuls les rôles applicatifs sont retirés, puis le compte est désactivé et le retrait consigné |
| [`Releve.Tests.ps1`](tests/Releve.Tests.ps1) | `New-Releve.ps1` avec des outils d'audit factices : quatre fichiers, seuls les comptes désactivés, aucun écrasement, rien de laissé si l'audit est incomplet |
| [`Seal.Tests.ps1`](tests/Seal.Tests.ps1) | Le scellement : empreinte de chaque fichier, refus d'un second scellement, détection d'un fichier modifié, retiré ou ajouté et contrôle de toute campagne scellée du dépôt |
| [`Quality.Tests.ps1`](tests/Quality.Tests.ps1) | Analyse statique (PSScriptAnalyzer) de tous les scripts, zéro avertissement avec les réglages de [`PSScriptAnalyzerSettings.psd1`](PSScriptAnalyzerSettings.psd1) et encodage UTF-8 avec BOM (sans lui, Windows PowerShell 5.1 lit mal les accents) |

Le contenu des fichiers est comparé ligne à ligne, sans tenir compte de leur ordre : à score égal,
Windows PowerShell 5.1 et PowerShell 7 ne classent pas « IT-Standard » et « ITSM-Deploiement » dans
le même ordre (le premier ignore le tiret, le second non). L'ordre qui a un sens, par reviewer puis
par risque décroissant, est vérifié à part.

```powershell
Install-Module Pester -RequiredVersion 6.2.0 -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser
Invoke-Pester .\tests
```

## 🔐 Sécurité & précautions

- Ces scripts ne se connectent à aucun annuaire : ils ne consomment que des CSV/JSON déjà
  exportés. Aucune donnée d'authentification en jeu ici (voir
  [LDAP-App-Role-Audit](https://github.com/Anne-LaureS/LDAP-App-Role-Audit) pour la partie
  connexion LDAP).
- Le champ `Decision` est comparé en minuscules et sans espaces superflus (`.Trim().ToLower()`)
  pour tolérer les variations de saisie manuelle (`Revoke`, `REVOKE`, `revoke `) sans faux
  négatif silencieux.
- `Find-SoDViolations.ps1` et `New-CertificationCampaign.ps1` ne sautent que les lignes sans
  aucun membre (`Members` vide) : un `Role` vide reste un accès légitime (accès direct à
  l'application) à traiter, pas une ligne à ignorer.
- Les révocations produites par `Complete-CertificationCampaign.ps1` sont une **liste
  d'actions à exécuter manuellement** (ou via votre outil de provisioning existant : voir
  [IAM-JML-Lifecycle](https://github.com/Anne-LaureS/IAM-JML-Lifecycle), qui peut exécuter ces
  révocations sur Active Directory) : ce script ne modifie aucun annuaire lui-même.
- **Fichiers `.ps1` et `.json` avec BOM UTF-8** : Windows PowerShell 5.1 lit mal les accents
  sans ce marqueur en tête de fichier (texte corrompu, voire erreur de syntaxe). Si vous
  éditez ces fichiers ou en ajoutez de nouveaux (ex: vos propres règles SoD), sauvegardez-les
  en UTF-8 avec BOM (`utf-8-sig`), pas en UTF-8 simple.

---

## 📜 Licence

Publié sous licence [MIT](LICENSE) © 2026 Anne-LaureS : réutilisation libre, à condition de conserver la
mention de copyright. Fourni « tel quel », sans garantie.
