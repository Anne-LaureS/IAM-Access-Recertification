# 🔐 Connexion à midPoint par Okta, avec deux facteurs

midPoint est l'outil le plus sensible du lab : il attribue et retire les rôles, y compris dans
l'Active Directory. Selon la règle du dépôt, une application Très élevé exige deux facteurs, et un
outil qui administre les accès hérite de la criticité la plus haute de ce qu'il administre. La
connexion à midPoint passe donc par Okta (OpenID Connect), sous la politique « Lab - MFA
obligatoire ».

## 🚪 Accès

| Accès | Adresse | Authentification |
|---|---|---|
| Administration courante | http://localhost:8888/midpoint/auth/okta | Okta, deux facteurs |
| Accès de secours | http://localhost:8888/midpoint | mot de passe local `administrator` |

midPoint propose le fournisseur « okta » ; Okta présente sa page de connexion pour « Lab - midPoint »,
demande l'identifiant, le mot de passe puis le second facteur, et l'utilisatrice arrive dans midPoint
avec le rôle Superuser :

<img src="../captures/76-okta-connexion-midpoint.png" alt="Page de connexion Okta pour Lab - midPoint" width="360">

Le compte midPoint porte l'**identifiant Okta** (`sub`) de l'utilisatrice, pas son adresse : aucune
donnée personnelle n'est stockée dans midPoint. Il n'a pas de mot de passe local.

Dans le contrôle MFA d'Okta-SSO-Debug-Lab (`Test-OktaMfaPolicy.ps1`), « Lab - midPoint » est classée
Très élevé par `iam-tools-criticality.json` : deux facteurs exigés, deux obtenus, conforme.

## 🔧 Mise en place

[`Set-MidpointOktaSso.ps1`](../Set-MidpointOktaSso.ps1), rejouable, configure les deux côtés par leurs
API :

| Où | Quoi |
|---|---|
| Okta | application OIDC web « Lab - midPoint », assignée à l'utilisatrice, politique « Lab - MFA obligatoire » |
| midPoint | utilisateur nommé d'après l'identifiant Okta, rôle Superuser |
| midPoint | module d'authentification OIDC `okta` (secret client chiffré par midPoint) et séquence `okta-sso`, **non par défaut** : le formulaire de connexion reste disponible en secours |

```powershell
./Set-MidpointOktaSso.ps1 -OktaDomain integrator-1234567.okta.com -Credential (Get-Credential administrator)
```

## 🎯 Points de configuration

**Adresses d'Okta déclarées explicitement.** midPoint 4.10 ne déduit pas les adresses du fournisseur
à partir de son émetteur (`issuerUri`) : sans elles, le module ne se construit pas
(`authorizationUri cannot be empty`). Le script les lit dans la découverte d'Okta
(`/.well-known/openid-configuration`) : autorisation, jeton, informations utilisateur, clés,
déconnexion.

**Adresse de retour propre à midPoint.** Elle a la forme
`/midpoint/auth/<suffixe>/<module>/authenticate/<registrationId>`, et non `/login/oauth2/code/<id>`
comme une application Spring classique ; Okta refuse toute autre adresse (`illegal_redirect_uri`).
Après déconnexion, midPoint renvoie vers une adresse qu'Okta doit aussi connaître : le script
enregistre les variantes de l'adresse de midPoint.

**Racine de certification d'Okta dans le magasin de confiance de midPoint.** midPoint utilise son
propre magasin (`/opt/midpoint/var/keystore.jceks`), qui ne contient au départ aucune autorité de
certification : sans elle, l'échange du code contre le jeton échoue (`the trustAnchors parameter must
be non-empty`). Seule la racine qui signe le certificat d'Okta, DigiCert Global Root G2, y est
ajoutée, depuis les certificats du JDK du conteneur :

```bash
cd midpoint-lab
docker compose exec midpoint_server sh -c '
  CA=$(dirname $(dirname $(readlink -f $(command -v keytool))))/lib/security/cacerts
  keytool -exportcert -rfc -keystore $CA -storepass changeit -alias digicertglobalrootg2 -file /tmp/g2.pem
  keytool -importcert -noprompt -storetype jceks -keystore /opt/midpoint/var/keystore.jceks \
          -storepass changeit -alias digicert-global-root-g2 -file /tmp/g2.pem && rm /tmp/g2.pem'
docker compose restart midpoint_server
```

## 🩺 Diagnostic

Deux journaux se complètent :

- le **journal système d'Okta** (Rapports > Journal système, ou `GET /api/v1/logs`) montre jusqu'où va
  la connexion : défi MFA, code d'autorisation délivré, jeton émis ou non ;
- le **journal de midPoint**, avec les catégories `com.evolveum.midpoint.authentication` et
  `org.springframework.security.oauth2` en DEBUG (Configuration système > Journalisation), donne la
  cause d'un échec au retour d'Okta.

## 🚧 Limites

- L'accès de secours par mot de passe reste ouvert : en production, il serait restreint (réseau,
  compte sous coffre-fort, alerte à chaque usage).
- Une seule utilisatrice passe par Okta. Pour généraliser, les comptes midPoint seraient rapprochés
  des comptes Okta par un identifiant commun (login AD synchronisé dans Okta), au lieu du `sub`.
- Okta n'est pas une ressource provisionnée par midPoint dans ce lab : il authentifie seulement.
