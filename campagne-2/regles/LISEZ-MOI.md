# 📌 Règles figées de la campagne 2

Copie des règles et critères avec lesquels `campagne-2/` est générée. Ils sont lus par la campagne **à la place** des fichiers vivants de la racine, pour que l'évolution des règles ne réécrive pas la campagne 1.

- **Régénérée le 2026-12-19** (campagne non scellée, échéance 2026-12-28) avec cinq règles SoD passées de « À valider » à « Validée » : KYC Analyste + Validateur, IAM Provisioning + Approbateur, IAM Création de comptes + Approbateur, ERP Modification des tiers + Approbateur, ITSM Déploiement + Approbateur des changements.
- **Les décisions déjà prises sont reprises** (5 lignes). Aucun accès n'est retiré par cette régénération.
- **Dates** : relevé audité `sample-data/apres-remediation/Audit_ResolveNested.csv`, détection et échéances calculées au **2026-11-28**, comme pour la campagne 1.
- `sod-rules.json` et `app-criticality.json` de ce dossier portent la validation ; ceux de la racine ne l'ont pas encore, pour laisser la campagne 1 intacte (voir le plan de campagnes figées).

| Fichier | SHA-256 |
|---|---|
| `admin-tools.json` | `73cbaf2601b8c35d41c43f06cc26635c3ee654a0ee0f92940f2da6b806dfee2f` |
| `app-criteria.json` | `728da72d409522568bc2f8fa31eaf3332de0f342513df8ea14d639fdda68b2f2` |
| `app-criticality.json` | `c20ee5e42f90cd1c0419f6bc4a761385e8981715f81907bb4940900ab6b3217e` |
| `app-owners.json` | `b1d917a75d5fa913c4f459b9e63f346e75d660abbc7f1dc9a8604f237f1da3be` |
| `sod-exceptions.json` | `5998a0ce48aa213b979ecc1aec9768cc4529f784e081b175a5b2e8694fc7e46b` |
| `sod-rules.json` | `a810189da466f4306918b25b3b6ba233da05d131a96fcd966c017b2a4f3a4906` |
