# HA Tray

HA Tray place les états et commandes Home Assistant directement dans la barre des menus de macOS. L’application est écrite entièrement en Swift 6, SwiftUI et AppKit pour Apple silicon.

## Fonctionnalités

- un panneau `MenuBarExtra` compact qui adopte le Liquid Glass et les rayons système de macOS 27, sans icône permanente dans le Dock ;
- autant de raccourcis que souhaité, réordonnables et personnalisables ;
- vue par catégories entièrement facultative, activée par un seul interrupteur et générée automatiquement depuis les pièces Home Assistant et les types d’entité ;
- sous-menus adjacents compacts avec survol bleu système, pictogrammes Phosphor monochromes contextuels et navigation Échap ;
- capteurs température/humidité sélectionnables, regroupés dans un pied compact au bas de leur pièce ;
- nom, SF Symbol, couleur et type de contrôle configurables ;
- icône automatique, personnalisée ou masquée pour chaque raccourci ;
- précision numérique réglable de 0 à 6 décimales, avec formatage localisé ;
- icône principale dynamique selon le domaine, la `device_class` et l’état ;
- détection automatique stricte des contrôles à partir du domaine, des options et de `supported_features`, sans action générique sur les entités inconnues ;
- commandes lumière complètes selon les capacités annoncées : interrupteur, luminosité, température du blanc et couleur ;
- contrôle de couleur activable par raccourci dans les réglages, tout en conservant luminosité et température du blanc ;
- lignes lumière compactes sur un seul rail : température, couleur, luminosité et interrupteur ont chacun leur zone d’action, avec éditeur chaud–froid intégré sous la ligne et apparition animée uniquement après réception des valeurs confirmées ;
- commandes adaptées aux interrupteurs, ventilateurs, volets et vannes (ouverture, fermeture, arrêt et position), serrures, scènes, scripts, boutons, lecteurs multimédias, aspirateurs et climats ;
- lignes compactes pour les climats et capteurs, avec jauge de batterie automatique, forcée ou masquée ;
- réglages climatiques détaillés dépliables dans le menu, comme pour les lumières : consigne ou plage réglable par flèches et saisie directe, humidité, modes, préréglage, ventilation et oscillation uniquement lorsque Home Assistant les expose ;
- menus natifs pour `input_select` et `select`, curseurs pour `number`/`input_number`, saisie validée pour `text`/`input_text`, dates, heures, compteurs et minuteurs ;
- états en lecture seule pour les capteurs et domaines inconnus ;
- action Home Assistant personnalisée (`domain.service`) pour les cas avancés ;
- bascule automatique entre adresse locale et adresse distante après changement de réseau ou sortie de veille ;
- un seul WebSocket Home Assistant persistant, abonné uniquement aux entités épinglées et aux capteurs de pied sélectionnés ;
- registres de pièces/appareils/entités chargés une fois à l’activation de la vue par catégories, puis mis en cache 30 minutes ;
- catalogue complet chargé uniquement à l’ouverture de l’ajout d’entités, puis mis en cache brièvement ;
- actualisation au choix à chaque changement d’état ou toutes les 5 secondes à 5 minutes ;
- repli REST avec temporisation exponentielle si le temps réel est interrompu ;
- commandes continues regroupées en conservant toujours la dernière valeur, pour des curseurs fluides sans trafic inutile ;
- jeton conservé dans le Trousseau macOS ;
- ouverture optionnelle à la connexion via `SMAppService`.
- fenêtre de réglages ramenée au premier plan, avec icône Dock uniquement pendant son ouverture.
- réglages en `NavigationSplitView`, avec sidebar, formulaires et contrôles natifs adaptés automatiquement à macOS 27.

## Compatibilité

- Mac Apple silicon (`arm64`) uniquement ;
- macOS 14 ou ultérieur ;
- préparé pour macOS 27 Golden Gate ;
- compilation recommandée avec Xcode 26 stable, plus une validation avec Xcode 27/SDK 27 pendant la préversion puis une compilation finale avec la toolchain publiée.

Golden Gate étant encore en préversion en août 2026, il n’est volontairement pas la version minimale. HA Tray s’appuie sur les contrôles et matériaux système afin d’adopter automatiquement son apparence, sans empiler des effets de verre coûteux dans la liste.

Le code et l’interface sont conçus pour macOS 27, mais la certification Golden Gate définitive reste conditionnée à la toolchain Xcode 27 finale d’Apple. La version minimale reste macOS 14 afin de ne pas réserver inutilement l’application aux seuls Mac les plus récents.

## Construire l’application

```sh
./scripts/build-app.sh
```

Le résultat est créé dans `dist/HA Tray.app`. Copiez-le dans `/Applications`, puis ouvrez-le. Sans option, la signature générée localement est ad hoc : une recompilation peut donc faire redemander les autorisations ou perdre l’accès au jeton du Trousseau. Pour une identité de développement stable :

```sh
SIGNING_IDENTITY="Apple Development: Votre Nom (TEAMID)" ./scripts/build-app.sh
```

Une distribution à d’autres utilisateurs demande une signature **Developer ID Application**, le Hardened Runtime et une notarisation/stapling Apple. Le script local ne prétend pas produire une livraison Gatekeeper prête à publier.

Le projet peut aussi être ouvert directement dans Xcode à partir de `Package.swift`.

## Configuration Home Assistant

1. Dans Home Assistant, ouvrez votre profil utilisateur.
2. Créez un **jeton d’accès longue durée** tout en bas de la page.
3. Dans les réglages de HA Tray, renseignez :
   - l’adresse locale, par exemple `http://homeassistant.local:8123` ;
   - l’adresse distante HTTPS, par exemple Home Assistant Cloud/Nabu Casa ;
   - le jeton.
4. Si l’adresse locale utilise HTTP, préférez d’abord configurer HTTPS local. À défaut, activez **Autoriser HTTP uniquement sur ce nom de Wi-Fi**, puis capturez le Wi-Fi actuel. macOS demandera l’accès à la localisation pour lire son nom. Cette barrière réduit les connexions accidentelles, mais un SSID peut être usurpé et ne remplace pas le chiffrement HTTPS.
5. Cliquez sur **Tester**, puis **Enregistrer**.
6. Ajoutez les entités dans la rubrique **Raccourcis**.

En mode automatique, la sonde locale est limitée à deux secondes. Si elle échoue, HA Tray essaie immédiatement l’adresse distante. Une adresse distante en HTTP est refusée. Une adresse locale en HTTP n’est essayée que lorsque le Wi-Fi courant correspond au réseau de confiance enregistré ; sinon HA Tray conserve le jeton et utilise l’accès HTTPS distant.

Sur un Mac relié uniquement en Ethernet, aucun nom de Wi-Fi n’est disponible : utilisez HTTPS pour l’adresse locale, ou l’accès distant HTTPS. Les noms LAN personnalisés tels que `ha.home.arpa` doivent eux aussi utiliser HTTPS ; le mode HTTP volontairement restreint n’accepte que `localhost`, `.local` et les adresses IP privées.

## Tests

```sh
./scripts/test.sh
```

Les tests couvrent la normalisation et la sécurité des adresses, le décodage des états Home Assistant, la sélection des icônes, les appels de services par domaine et la génération des catégories automatiques.

## Architecture

```text
SwiftUI MenuBarExtra / Réglages
              │
        AppModel @MainActor
              │
   ┌──────────┼───────────┐
   │          │           │
REST actor  WebSocket   NWPathMonitor
   │          │           │
   └──────── Home Assistant ┘
              │
       Keychain + UserDefaults
```

Les snapshots des raccourcis restent en mémoire et sont indexés par `entity_id`. Le catalogue complet n’est demandé qu’à l’ouverture de la feuille d’ajout. Aucun état temps réel n’est écrit sur disque et aucun timer rapide n’est utilisé. Un sous-ensemble d’icônes Phosphor et le dessin du curseur adapté d’Itsyhome sont embarqués sous licence MIT ; les avis sont dans `THIRD_PARTY_NOTICES.md`.

Le mode **Quand l’état change** est recommandé : il utilise un seul WebSocket ciblé et ne fait aucun polling régulier. Le mode **Toutes les X secondes** coupe ce flux et interroge uniquement les entités épinglées à l’intervalle choisi.

## Sécurité

- le jeton n’est jamais placé dans `UserDefaults`, les logs ou les fichiers du projet ; il utilise le Trousseau macOS compatible avec la signature ad hoc locale (une distribution Apple signée pourra migrer vers le Data Protection Keychain) ;
- HTTPS est obligatoire pour l’adresse distante ;
- HTTP local exige une acceptation explicite et la correspondance du nom de Wi-Fi, avec un avertissement clair sur les limites de cette protection ;
- l’app n’accepte pas les certificats TLS invalides ;
- ATS autorise uniquement le réseau local (`NSAllowsLocalNetworking`), pas les chargements arbitraires ;
- le bundle livré par le script active l’App Sandbox et l’accès réseau client.

Pour une version distribuée largement, la prochaine étape d’authentification recommandée est OAuth/IndieAuth Home Assistant afin de remplacer la saisie manuelle du jeton longue durée.
