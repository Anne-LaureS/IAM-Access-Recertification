# 🗓️ Relevés datés de l'annuaire

Un dossier par date : l'audit des rôles applicatifs tel qu'il est **ce jour-là**, et la vérification des
révocations décidées par la campagne. La campagne close et ses fichiers, à la racine, ne changent pas.

| Fichier | Contenu |
|---|---|
| `Audit_Direct.csv` | membres directs des 21 applications (`Get-LdapAppRoleAudit.ps1`) |
| `Audit_ResolveNested.csv` | membres effectifs, groupes imbriqués compris |
| `Remediation_Verification.csv` | révocations vérifiées, en attente ou hors délai (`Test-RemediationApplied.ps1`) |

L'audit se fait en lecture seule avec le compte de service du JIT, retiré du coffre (retrait consigné).

## 2026-12-16

- 171 accès.
- Révocations : **9 hors délai**, 4 vérifiées, 2 en attente.
- Deux retraits hors campagne par rapport à l'audit du 28/11 : `old-user02` (`Paiements-Consultation`) et
  `former-employee` (`Paiements-Validateur`), absents du journal de remédiation.

Ces relevés alimentent AccessRisk (IAM-Governance-Roadmap), qui calcule le risque sur les accès actuels.
