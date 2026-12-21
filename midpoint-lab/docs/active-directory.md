[← Retour au README](../README.md)

# 🔌 Connexion à Active Directory

Cette partie branche midPoint sur un contrôleur de domaine de test (`DC1.society.local`, Windows
Server 2022), le même que celui des autres dépôts de ce compte.

**Joignabilité.** Avant toute configuration, les ports 389 (LDAP) et 636 (LDAPS) du contrôleur ont
été testés depuis Windows, depuis WSL et **depuis le conteneur midPoint** : ouverts dans les trois
cas et le nom `DC1.society.local` est résolu depuis le conteneur.

**Compte de service dédié.** Plutôt que de réutiliser un compte administrateur, un compte
`svc-midpoint` est créé : membre de « Utilisateurs du domaine » seulement, ce qui suffit à *lire*
l'annuaire. Le mot de passe est saisi dans la console (jamais dans une commande ni dans le dépôt).

```powershell
$mdp = Read-Host -AsSecureString "Mot de passe de svc-midpoint"
New-ADUser -Name "svc-midpoint" -SamAccountName "svc-midpoint" -UserPrincipalName "svc-midpoint@society.local" -Description "Compte de service midPoint (lecture seule, lab)" -AccountPassword $mdp -PasswordNeverExpires $true -CannotChangePassword $true -Enabled $true
```

Le nom distinctif du compte, tel que le renvoie l'annuaire, est celui qu'attend le connecteur :

```powershell
(Get-ADUser svc-midpoint).DistinguishedName
# CN=svc-midpoint,CN=Users,DC=society,DC=local
```

![Création du compte de service et nom distinctif](../captures/45-ad-compte-service.png)

| Choix | Raison |
|---|---|
| aucun groupe d'administration | la lecture de l'annuaire suffit pour importer et pour détecter les comptes dormants |
| mot de passe sans expiration | un compte de service qui expire interrompt la synchronisation sans prévenir |
| ne peut pas changer son mot de passe | évite une modification accidentelle |

**Ressource dans midPoint.** Création « à partir de zéro » avec le connecteur Active Directory (`AdLdapConnector`), état *Actif (production)*. Elle coexiste avec la ressource CSV :

![Ressources et connecteurs](../captures/46-ad-ressources-connecteurs.png)

![Configuration du connecteur](../captures/48-ad-configuration-connecteur.png)

Après la connexion, midPoint découvre les contextes de l'annuaire et propose le contexte de base :

![Contexte de base découvert](../captures/49-ad-contexte-de-base-decouvert.png)

**Classes d'objets.** Le schéma de l'annuaire en expose 269 ; seules trois sont retenues :
`user`, `group` et `organizationalUnit`.

![Classes sélectionnées](../captures/50-ad-schema-classes-selectionnees.png)

**Type d'objet.** Un seul type, « Comptes AD » : sorte *Compte*, classe `user`, créant un *Utilisateur*,
sans contexte de base, donc sur tout le domaine. Un premier essai limitait le type à
`OU=Utilisateurs` ; le périmètre a été élargi pour que midPoint voie les mêmes comptes que
l'inventaire des scripts.

**Mappings et synchronisation.** Le type porte cinq mappings *inbound* et les trois réactions de
synchronisation du lab CSV (*non apparié* crée l'utilisateur, *non lié* lie, *lié* synchronise). Ils sont
posés dans la définition XML de la ressource :

| Attribut AD | Champ midPoint |
|---|---|
| `sAMAccountName` | `name` |
| `givenName` | `givenName` |
| `sn` | `familyName` |
| `cn` | `fullName` |
| `mail` | `emailAddress` |

**Import.** Le premier import d'un seul compte (`Bind Test`) a validé la chaîne connexion, mappings et
synchronisation :

![Premier compte importé](../captures/54-ad-bind-test-importe.png)

L'import porte ensuite sur tout le domaine (unités `Utilisateurs`, `Admins`, `Leavers` et conteneur
`Users`) :

| Après l'import complet | Valeur |
|---|---|
| Utilisateurs midPoint | 121 (12 du CSV, 108 de l'AD, `administrator`) |
| Comptes AD rattachés (`LINKED`) | 108 |
| dont comptes machine (`$`) | 6 |
| Utilisateurs désactivés | 9 |

![Import complet](../captures/56-ad-import-complet.png)

**Les comptes machine sont dans le périmètre.** Dans Active Directory, la classe `user` inclut aussi les
objets ordinateur (`DC1$`, `LAPTOP-…$`). midPoint les importe donc comme des utilisateurs. C'est
utile pour voir un poste encore actif alors que son propriétaire est désactivé, mais cela donne 108
comptes là où l'inventaire des scripts en compte 102 : toute comparaison doit se faire sur le même
périmètre.

**État d'activation.** Le connecteur traduit l'indicateur `userAccountControl` en état d'activation ;
un mapping *inbound* (`activation/administrativeStatus`, tel quel) le reporte sur l'utilisateur.

## 🔎 Comparaison avec les scripts PowerShell : les comptes à risque

Le script `Find-DormantAccounts.ps1` a été relancé sur l'annuaire du 11/10/2026 (inventaire de 102 comptes,
audit des rôles de 20 applications, référentiel RH simulé de 97 lignes) : **10 constats sur 8 comptes**.

**Première mesure : midPoint seul.** Avec l'AD comme unique source, midPoint retrouve les 8 comptes dans
le même état, mais ne reproduit aucun signal : il ne connaît ni le référentiel RH, ni les groupes, ni
la dernière connexion.

**Seconde mesure : le référentiel RH comme deuxième source.** Le fichier est ajouté comme ressource CSV
(`Référentiel RH`) et ses comptes sont rattachés aux utilisateurs de l'AD par `SamAccountName`.

![Les trois ressources](../captures/57-trois-ressources.png)

![Comptes du référentiel RH rattachés](../captures/58-referentiel-rh-comptes-lies.png)

| Signal du script | Constats | Retrouvés avec midPoint + RH |
|---|---|---|
| Orphelin (compte absent du RH) | 6 | **6 sur 6** : les mêmes comptes, vus comme des utilisateurs sans compte RH |
| Leaver encore actif | 2 | **2 sur 2** : RH `Left` et utilisateur encore actif |
| Désactivé avec accès | 1 | non : les groupes d'accès ne sont pas lus |
| Dormant | 1 | non : la dernière connexion n'est pas lue |

Deux précisions sur la méthode et ses limites :

- Ces résultats sont obtenus **par requête sur la base de midPoint**, pas par un rapport natif : midPoint
  détient les faits (un utilisateur a ou non un compte RH, son état d'activation), la règle de
  détection est écrite à côté.
- Le rapprochement par nom échoue pour **un compte renommé** : il figure sous son ancien nom dans le RH
  et sous le nouveau dans l'AD, donc il apparaît à la fois comme orphelin et comme compte RH sans
  équivalent. Un vrai IGA rapproche sur un identifiant stable (matricule), pas sur le login.

Le compte de service créé pour ce lab (`svc-midpoint`) ressort aussi comme orphelin : un compte
technique non déclaré, ce qu'un inventaire rigoureux doit faire remonter.

**Dernière connexion.** Le connecteur expose l'attribut `lastLogon` (entier long au format horodatage
Windows), mais l'annuaire de test n'en renseigne que 4 sur 102 comptes, dont un seul assez ancien pour
être dormant. L'attribut n'apparaît pas dans la fiche d'un compte de l'interface et n'a pas été
exploité : avec une seule donnée, la détection n'apporterait aucune comparaison utile.

**Groupes d'accès.** Les groupes de `OU=Applications` sont importés comme rôles (61 rôles, correspondant
aux 61 rôles de l'audit PowerShell), puis chaque appartenance `memberOf` d'un compte devient une
attribution du rôle du même nom :

![Rôles issus des groupes](../captures/59-roles-issus-des-groupes.png)

| Appartenances (compte, rôle) | Valeur |
|---|---|
| Selon l'audit PowerShell (avec résolution des groupes imbriqués) | 166 |
| Retrouvées dans midPoint | **158** |
| Présentes dans midPoint mais pas dans l'audit | 0 |
| Manquantes | 8 |

Les 8 manquantes sont des appartenances **indirectes** : le compte est membre d'un groupe de rôle
(`G-ROLE-…`, dans `OU=Groupes`) qui est lui-même imbriqué dans le groupe de l'application.

![Appartenance directe à un groupe de rôle](../captures/60-ad-groupe-imbrique.png)

L'attribut `memberOf` ne renvoie que les appartenances directes : midPoint voit donc le groupe
`G-ROLE-…`, qui n'est pas un rôle importé. Les scripts PowerShell, lancés avec `-ResolveNested`,
suivent l'imbrication, ce que midPoint ne fait pas tant que ces groupes ne sont pas configurés comme
rôles reliés entre eux, ce qui n'a pas été fait ici.

**Désactivé avec accès.** Un utilisateur désactivé qui garde au moins une attribution de rôle : midPoint
en trouve **1**, le même compte que le script (1 sur 1).

**Rôles alibi : les rôles sans membre.** Un rôle « alibi » est défini mais quasi-inutilisé. Seul le cas
extrême a été mesuré : un rôle importé d'un groupe sans aucune attribution.

| | Rôles sans membre |
|---|---|
| Audit PowerShell (avec résolution des groupes imbriqués) | 2 |
| midPoint (appartenances directes) | 7 |

Les 5 rôles en plus (`Achats-Admin`, `Credit-Admin`, `KYC-Admin`, `Paiements-Admin`,
`Tresorerie-Admin`) sont des **faux positifs** : leur seul membre est indirect, par un groupe `G-ROLE-…`
imbriqué. midPoint les voit vides parce que la hiérarchie n'est pas modélisée : sans elle, ce contrôle
produit des faux positifs.

**Séparation des tâches (SoD).** Les 19 règles de `sod-rules.json` (deux accès incompatibles par règle ;
12 validées, 7 « À valider »)
sont traduites en **règles d'exclusion natives** de midPoint par
[`Set-MidpointSoDPolicies.ps1`](../Set-MidpointSoDPolicies.ps1) : chaque rôle `Access1` reçoit une règle de
politique (`policyRule`) dont la contrainte `exclusion` vise le rôle `Access2`, avec deux actions :

- `record` (**détection**) : après recalcul des utilisateurs, midPoint marque lui-même chaque attribution
  en conflit (situation `exclusionViolation`, avec le nom de la règle déclenchée) ;
- `approval` (**prévention**) : une nouvelle demande qui créerait un cumul ouvre un dossier d'approbation ;
  le rôle n'est attribué qu'après accord de l'approbateur (ici `administrator`, dans le rôle du RSSI).

```powershell
./Set-MidpointSoDPolicies.ps1 -Recompute   # demande le mot de passe administrator ; -PreventiveAction Approval par défaut
```

La règle apparaît dans les attributions du rôle `Paiements-Initiateur` : contrainte d'exclusion (`exc`),
ici en détection seule (`record`) ; l'action `approval` s'ajoute au même endroit :

![Règle d'exclusion sur le rôle Paiements-Initiateur](../captures/62-sod-regle-exclusion.png)

`dfabre` détient les deux rôles de cette règle ; c'est sur ces deux attributions que midPoint enregistre
la situation `exclusionViolation` lors du recalcul :

![Attributions de rôles de dfabre](../captures/63-sod-attributions-utilisateur.png)

Le formulaire d'attribution n'affiche pas cette donnée calculée ; elle se lit dans la vue XML de
l'utilisateur (« Modifier en mode brut », sans enregistrer). Sur l'attribution `Paiements-Initiateur`, le
bloc `triggeredPolicyRule` désigne le rôle en conflit (`conflictingObjectRef` : `Paiements-Validateur`),
et l'attribution est mise à jour par la tâche de recalcul des règles SoD :

![Violation enregistrée dans l'attribution de dfabre](../captures/65-sod-violation-xml.png)

Le recalcul est une tâche midPoint, lancée par le script sur les 121 utilisateurs :

![Tâche de recalcul terminée](../captures/64-sod-tache-recalcul.png)

Le script est rejouable (une règle déjà présente n'est pas dupliquée, ses actions sont remises à jour) et
écrit les violations relevées par midPoint dans [`SoD_Violations_midPoint.csv`](../SoD_Violations_midPoint.csv) :

![Exécution de Set-MidpointSoDPolicies.ps1 avec les 19 règles](../captures/69-sod-script-19-regles.png)

Les 19 règles couvrent les 9 archétypes du modèle de rôles. Quatre d'entre eux (attribuer un accès, créer
des comptes, modifier une donnée de référence, déployer, chacun contre l'approbation) s'appuient sur 6
groupes de `OU=Applications` (`IAM-Provisioning`, `IAM-CreationComptes`, `IAM-ApprobateurAcces`,
`ERP-ModificationTiers`, `ITSM-Deploiement`, `ITSM-ApprobateurChangement`), importés comme les autres :
midPoint compte 74 rôles. Les 7 règles « À valider » (KYC, Risques, SecOps et ces 4 archétypes) relèvent
chacune une violation, des deux côtés ; midPoint leur applique la détection seule, l'approbation
préventive étant réservée aux règles validées.

Comparaison avec `Find-SoDViolations.ps1` (avec résolution des groupes imbriqués), avant et après les
révocations de la recertification, exécutées puis vérifiées dans l'annuaire (README du dépôt, étape 5) :

| | Script PowerShell | midPoint (attributions directes) | Communes | Seulement dans midPoint |
|---|---|---|---|---|
| Avant les révocations | 21 | 20 | 20 | 0 |
| Après les révocations | 18 | 18 | 18 | 0 |

Avant, la seule violation que midPoint ne voit pas porte sur la règle « Admin cœur bancaire + Validateur
paiements » : l'accès administrateur de `cdurand` y est indirect, par le groupe imbriqué
`G-ROLE-COREBANKING-ADMIN`, invisible tant que la hiérarchie n'est pas modélisée. Les révocations
retirent `Paiements-Validateur` à `dfabre`, `Tresorerie-BackOffice` à `eloiseau`, `CRM-Lecture` à
`hguerin` et `cdurand` du groupe imbriqué ; l'import des comptes répercute ces retraits dans midPoint
(les attributions issues de `memberOf` disparaissent avec le groupe) et les deux outils convergent.

La SoD est évaluée **nativement** par midPoint (règles d'exclusion) et non par une requête sur les
attributions.

### 🛡️ Contrôle préventif : approbation plutôt que blocage

midPoint propose deux actions préventives sur une règle d'exclusion. Les deux sont comparées sur un
utilisateur de test (`sod-test`), sur la règle « Paiements : Initiateur + Validateur ».

**Exemple : le blocage (`enforcement`).** L'attribution de `Paiements-Validateur` à un détenteur de
`Paiements-Initiateur` est refusée net :

![Refus de l'attribution par la règle SoD](../captures/66-sod-enforcement-refus.png)

Mais le blocage s'applique aussi aux comptes **déjà** en violation : le recalcul de `dfabre`, qui cumule
déjà les deux rôles, échoue avec la même erreur. Tant que le cumul n'est pas retiré, plus aucune
opération ne passe sur ces comptes, y compris leur désactivation au départ de l'entreprise. Le blocage
suppose donc d'avoir d'abord retiré tous les cumuls existants.

**Configuration retenue : l'approbation (`approval`).** La même demande n'est ni appliquée ni refusée :
midPoint ouvre un dossier et attend la décision de l'approbateur. Le rôle n'est pas attribué tant que la
demande n'est pas approuvée :

![Demande de cumul en attente d'approbation](../captures/67-sod-approbation-en-attente.png)

Avec l'approbation, les comptes déjà en violation restent recalculables (recalcul des 121 utilisateurs
sans erreur, toutes les violations toujours relevées). Elle est préférée au blocage pour deux raisons :

- **plus souple** : elle n'immobilise pas les comptes existants, qui sont traités en campagne de
  recertification selon les délais de `Find-SoDViolations.ps1` ;
- **adaptative** : un cumul justifié peut être accordé par l'approbateur et tracé dans le dossier, au lieu
  d'exiger une modification de la règle. C'est le pendant, dans midPoint, de `sod-exceptions.json`.

Le blocage reste disponible (`-PreventiveAction Enforcement`) pour les règles qu'on voudrait rendre
strictement non négociables, une fois les cumuls existants retirés.

**Attention à l'horloge.** midPoint refuse de travailler si l'heure recule de plus de 10 secondes
(« The time has moved back… » dans ses journaux) : la tâche de recalcul s'arrête alors en erreur. Sous
Windows + WSL, cela arrive quand l'horloge de Windows n'est plus synchronisée : WSL se recale sur un
serveur de temps, puis reçoit de nouveau l'heure de Windows. Correctif, dans un PowerShell administrateur :
`Restart-Service w32time ; w32tm /resync /force`.

## ⚖️ Comparaison à périmètre égal

Les scripts `Get-LdapAppRoleAudit.ps1` et `Find-SoDViolations.ps1` ont été relancés **sans**
`-ResolveNested`, pour ne voir que les appartenances directes, comme midPoint :

| | Scripts (directes) | midPoint | Écart |
|---|---|---|---|
| Appartenances (compte, rôle) | 158 | 158 | aucun, les mêmes couples |
| Violations SoD (12 règles validées) | 13 | 13 | aucun |
| Signaux « orphelin », « leaver », « désactivé avec accès » | 6, 2, 1 | 6, 2, 1 | aucun |
| Rôles alibi (sans membre) | 2 | 7 | définition différente |

Pour les rôles vides, l'audit compte comme membre un groupe imbriqué (par exemple `G-ROLE-…` dans
`CoreBanking-Admin`), même sans résolution : le rôle n'est donc pas vide pour le script. midPoint, qui ne
compte que des utilisateurs, voit ces rôles vides.
