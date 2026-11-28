# Campagne de certification native, avec révocation appliquée dans l'AD

La recertification du dépôt est conçue en scripts PowerShell : campagne en CSV, décisions, révocations
à exécuter puis vérifiées dans l'annuaire. Cette page rejoue la même revue **dans midPoint**, sur une
application (Paiements-SEPA, 4 rôles), pour comparer ce que l'outil IGA apporte et ce qu'il ne fait
pas tout seul.

## Mise en place

[`Set-MidpointCertification.ps1`](../Set-MidpointCertification.ps1) prépare tout, de façon rejouable :

| Élément | Réglage | Pourquoi |
|---|---|---|
| Compte de service AD `svc-midpoint` | droit d'écrire l'attribut `member` des 4 groupes Paiements-SEPA, rien d'autre (`dsacls … /G 'SOCIETY\svc-midpoint:WP;member'`) | moindre privilège : midPoint peut retirer un membre de ces groupes, pas créer, modifier ni supprimer un compte |
| Ressource AD | association `ri:group` **tolérante** | midPoint ajoute ou retire seulement les groupes que lui donnent ses rôles ; les autres appartenances ne sont jamais retirées |
| Ressource AD | `assignmentPolicyEnforcement` = `relative`, mapping d'existence toujours vrai | un retrait de rôle est répercuté sur le compte, mais un compte AD n'est jamais supprimé |
| 4 rôles Paiements-SEPA | inducement `associationFromLink` | chaque rôle pose son groupe AD sur le compte du titulaire |
| Propriétaire des rôles | `mriviere` (Marion Riviere), relation `owner` | elle reçoit la revue (`useTargetOwner`) |
| Définition de campagne | périmètre : attributions de ces 4 rôles ; une phase de 14 jours ; remédiation automatique | |

Marion Riviere a reçu, pour la démonstration, un mot de passe midPoint et les rôles système End user,
Reviewer et Approver.

## Déroulé

La définition apparaît dans **Certification > Définitions de campagne** ; la campagne est créée puis
démarrée par l'administrateur :

![Définition et campagne créée](../captures/70-certif-definition-creee.png)

![Campagne en phase de revue](../captures/71-certif-campagne-en-revue.png)

midPoint retient **11 attributions** et les confie toutes à la propriétaire :

![11 éléments à revoir, tous confiés à Marion Riviere](../captures/72-certif-campagne-11-elements.png)

Marion Riviere se connecte et décide dans **Certification > Mes campagnes actives** : deux
révocations (`old-user02`, compte orphelin ; `former-employee`, leaver encore actif), deux
acceptations (`aleclerc`, `bvasseur`). Chaque décision est enregistrée par l'outil, avec l'identité
de la personne connectée :

![Vue de la reviewer](../captures/73-certif-vue-reviewer-mriviere.png)

À la clôture, la remédiation applique les deux révocations :

![Campagne 2 close : 2 révocations remédiées](../captures/75-certif-campagne2-remediee.png)

Vérification directe dans l'annuaire après la remédiation :

```
Paiements-Consultation : aleclerc, bvasseur                     (old-user02 retiré)
Paiements-Validateur   : bhenry, cdurand                        (former-employee retiré)
old-user02      : compte présent, aucun groupe applicatif
former-employee : compte présent, Monetique-Legacy-Operateur    (groupe non géré : intact)
```

## Ce que la démonstration a montré

**1. Une révocation sans provisioning ne tient pas.** Dans la première campagne
([capture](../captures/74-certif-campagne1-remediee.png)), midPoint a remédié les deux révocations… dans
sa base seulement : les rôles n'étaient pas encore reliés à leurs groupes AD. Au premier import
suivant, l'AD, source des appartenances, a remis les deux accès. Un outil IGA qui n'écrit pas dans les
applications ne fait que constater ; c'est ce qui a justifié de lui donner un droit d'écriture, limité.

**2. Modifier un rôle demande l'accord de son propriétaire.** Les liens vers les groupes AD, posés après
la désignation de la propriétaire, sont restés en attente : midPoint a ouvert une demande
d'approbation par rôle, adressée à Marion Riviere (**Cas > Mes travaux**). C'est une bonne règle de
gouvernance du catalogue de rôles, mais elle bloque sans bruit une modification technique : le script
pose donc les liens **avant** le propriétaire.

**3. midPoint laisse le propriétaire revoir son propre accès.** La ligne `mriviere / Paiements-Initiateur`
est confiée à Marion Riviere, avec les boutons Accepter et Révoquer. `New-CertificationCampaign.ps1`
l'aurait confiée à son suppléant. Dans midPoint, il faut le prévoir : une phase ou un reviewer
différent pour ces cas, ou une règle qui interdit l'auto-approbation.

**4. Les accès par groupe imbriqué échappent à la campagne.** `adm-mfabre` détient Paiements-Admin par
`G-ROLE-PAIEMENTS-ADMIN` : midPoint ne voit que les attributions directes, la ligne n'est pas proposée.
Les scripts, avec `-ResolveNested`, la voient. C'est la même limite que pour la SoD : tant que la
hiérarchie des groupes n'est pas modélisée, un accès Admin peut échapper à la revue.

## Scripts et outil IGA : qui fait quoi

| Besoin | Scripts PowerShell | midPoint (campagne native) |
|---|---|---|
| Écran de revue | non : un CSV à remplir | oui : « Mes campagnes actives » |
| Identité de celui qui décide | déclarée dans le CSV | celle de la personne connectée, tracée par l'outil |
| Révocation dans l'application | liste à exécuter, puis vérifiée (`Test-RemediationApplied.ps1`) | appliquée à la clôture, si le provisioning est configuré |
| Auto-revue | évitée (suppléant, comité) | à configurer |
| Accès par groupe imbriqué | vus (`-ResolveNested`) | invisibles tant que la hiérarchie n'est pas modélisée |
| Contexte de décision (SoD, compte à risque, priorité) | sur chaque ligne | non, par défaut |

Les deux se complètent : l'outil apporte l'écran, la traçabilité et l'exécution ; les contrôles du
dépôt restent utiles pour ce que l'outil ne voit pas ou ne vérifie pas.
