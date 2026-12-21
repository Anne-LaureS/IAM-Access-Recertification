# 🗓️ Relevés datés de l'annuaire

Un dossier par date : l'audit des rôles applicatifs tel qu'il est **ce jour-là** et la vérification des
révocations décidées par la campagne. La campagne close et ses fichiers, à la racine, ne changent pas.

| Fichier | Contenu |
|---|---|
| `Audit_Direct.csv` | membres directs des applications auditées (`Get-LdapAppRoleAudit.ps1`) |
| `Audit_ResolveNested.csv` | membres effectifs, groupes imbriqués compris |
| `Remediation_Verification.csv` | révocations vérifiées, en attente ou hors délai (`Test-RemediationApplied.ps1`) |
| `Accounts_Inventory.csv` | si un compte a été désactivé : logins désactivés seulement (`Get-LdapAccountInventory.ps1`) |

`Remediation_Execution_Log.csv`, à côté des dossiers, cumule les exécutions déclarées (tickets).

L'audit se fait en lecture seule avec le compte de service du JIT, retiré du coffre (retrait consigné).

`sod-decisions.json`, à côté des dossiers, enregistre les décisions prises après la campagne : règle SoD validée et
dérogation datée, avec son approbateur et son contrôle compensatoire. AccessRisk les applique à la date du relevé ; la
campagne close, à la racine, n'est pas réécrite. Première décision (16/12/2026) : `Fabien Guillot` garde son cumul
Admin + Analyste sur `Risques` jusqu'au 31/03/2027, malgré la révocation par défaut que prévoyait la clôture.

## 📸 Faire un nouveau relevé

```powershell
.\New-Releve.ps1     # depuis la racine du dépôt ; lecture seule sur l'AD
```

Le script crée le dossier daté avec les quatre fichiers ci-dessus. Il n'écrase rien et supprime le dossier si l'audit
est incomplet. Lancer ensuite `Get-IdentityRisk.ps1` (IAM-Governance-Roadmap). La cadence retenue est un relevé par
campagne ou par mois : elle donne une évolution dans le temps et permet de constater les délais dépassés. Les neuf
relevés du 16/12/2026 sont une exception : chacun prouve l'effet d'une correction.

## ✂ Appliquer les révocations hors délai

```powershell
.\Invoke-Revocation.ps1          # simulation : affiche les retraits prévus, ne modifie rien
.\Invoke-Revocation.ps1 -Apply   # retire les accès, puis consigne l'exécution
.\Invoke-Revocation.ps1 -Person 'Prénom Nom' -Apply   # sans attendre l'échéance, pour cette personne
```

Le script part de la vérification du relevé le plus récent. Il demande un compte autorisé à modifier les groupes et
ne traite que les lignes « Hors délai » à accès direct, quand le groupe et la personne sont trouvés sans ambiguïté.
Il écrit dans `releves/Remediation_Execution_Log.csv` (le journal de la campagne close n'est pas modifié). La preuve
reste le relevé suivant : nouvel audit, puis `Test-RemediationApplied.ps1` avec ce journal.

## 🔒 Neutraliser un compte orphelin

```powershell
.\Disable-OrphanAccount.ps1 -SamAccountName legacy-admin          # simulation
.\Disable-OrphanAccount.ps1 -SamAccountName legacy-admin -Apply   # retire ses rôles applicatifs et le désactive
```

Le compte n'est pas supprimé. Au relevé suivant, ajouter `Accounts_Inventory.csv`
(`Get-LdapAccountInventory.ps1`) pour qu'AccessRisk constate la désactivation.

## 📅 2026-12-19-2

Relevé du soir de la clôture de la campagne 2, lancé depuis le cockpit PilotIAM (page Campagne), après les 6 retraits
décidés par les responsables et approuvés par l'équipe IAM (tickets `REM-2026-084` à `REM-2026-089`). Le relevé de
l'après-midi, pris entre deux séries de retraits, est resté dans le cockpit (`PilotIAM/data/releves/2026-12-19`).

- 87 accès (6 de moins).
- Vérification des 97 révocations de la campagne 2 : 86 accès absents de l'annuaire et 11 en attente (échéance du
  03/01/2027). Sur les 86, **83 sont vérifiées avec leur ticket** ; 3 n'en ont pas : les retraits hors campagne de
  `former-employee` et `old-user02` (voir 2026-12-16) et celui d'`adm-cbonnin`, dont le ticket `REM-2026-022` porte sur
  le groupe imbriqué `G-ROLE-COREBANKING-ADMIN`.
- Vérification refaite le 21/12/2026 en lisant tous les journaux : la première, lancée depuis le cockpit, ne lisait que
  celui du cockpit et marquait les 86 « non tracées ». `New-Releve.ps1`, `Test-RemediationApplied.ps1` et le cockpit
  lisent désormais tous les journaux d'exécution.

## 📅 2026-12-16-9

Après `Disable-OrphanAccount.ps1 -SamAccountName old-user02 -Apply` : dernier compte orphelin du lab, désactivé. Il
n'avait plus de rôle applicatif, le journal de remédiation ne reçoit donc pas de ticket.

- 93 accès (inchangé).
- `Accounts_Inventory.csv` : `old-user02` apparaît désactivé.

## 📅 2026-12-16-8

Révocation par défaut de la clôture, appliquée aux utilisateurs courants : `default-revocations.csv` (61 accès jamais
revus, 40 personnes, échéance du 13/12) avec `Invoke-Revocation.ps1 -VerificationCsv .\releves\default-revocations.csv
-Apply` (tickets `REM-2026-023` à `REM-2026-083`).

- 93 accès (61 de moins).
- `Default_Verification.csv` : **61 vérifiées**, aucun échec.
- Exclus : 13 rôles d'administration (à passer en juste-à-temps), 3 comptes de service (à confirmer par leur
  propriétaire) et les 3 accès de `Fabien Guillot`.
- 12 rôles métier n'ont plus de titulaire, par exemple `ERP-Approbateur` et `KYC-Validateur`.

## 📅 2026-12-16-7

Privilège permanent remplacé par un accès juste-à-temps : `adm-cbonnin` retiré de `G-ROLE-COREBANKING-ADMIN`
(ticket `REM-2026-022`). Ensuite, accès de 15 minutes accordé par le JIT puis retiré par la tâche planifiée
(registre `JIT_Access_Ledger.csv` d'IAM-JIT-PAM).

- 154 accès (1 de moins) ; le groupe de rôle n'a plus de membre permanent.

## 📅 2026-12-16-6

Après `Disable-OrphanAccount.ps1 -SamAccountName test-user -Apply` (ticket `REM-2026-021`) : compte de test sans
propriétaire, rôle `CoreBanking-Consultation` retiré et compte désactivé.

- 155 accès (1 de moins).

## 📅 2026-12-16-5

Après `Disable-OrphanAccount.ps1 -Apply` sur trois comptes de personnes parties : `former-employee`, `stagiaire-2023` et
`old-user01` (tickets `REM-2026-018` à `REM-2026-020`). Rôle retiré, compte désactivé, aucun compte supprimé.

- 156 accès (3 de moins).

## 📅 2026-12-16-4

Après `Invoke-Revocation.ps1 -Person 'Jules Barre','Sabrina Lopes' -Apply` (tickets `REM-2026-016` et `REM-2026-017`),
fait avec `New-Releve.ps1`.

- 159 accès (2 de moins).
- Révocations : **15 vérifiées**, aucune en attente ni hors délai.

## 📅 2026-12-16-3

Après `Disable-OrphanAccount.ps1 -SamAccountName legacy-admin -Apply` (ticket `REM-2026-015`).

- 161 accès ; `legacy-admin` n'a plus de rôle et son compte est désactivé.
- `Accounts_Inventory.csv` : logins désactivés seulement.

## 📅 2026-12-16-2

Second relevé le même jour, après `Invoke-Revocation.ps1 -Apply` (tickets `REM-2026-006` à `REM-2026-014`).

- 162 accès (9 de moins).
- Révocations : **13 vérifiées**, 2 en attente, aucune hors délai.

## 📅 2026-12-16

- 171 accès.
- Révocations : **9 hors délai**, 4 vérifiées, 2 en attente.
- Deux retraits hors campagne par rapport à l'audit du 28/11 : `old-user02` (`Paiements-Consultation`) et
  `former-employee` (`Paiements-Validateur`), absents du journal de remédiation.

Ces relevés alimentent AccessRisk (IAM-Governance-Roadmap), qui calcule le risque sur les accès actuels.
