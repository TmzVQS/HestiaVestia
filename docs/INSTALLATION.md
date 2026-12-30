# Installer Logis

## 1. Installer Home Assistant

Home Assistant doit rester allumé en permanence : c'est lui qui lance les scénarios.

- **Sur un Mac** (puce Apple, macOS 14.5 ou plus récent) : utilise [Home Assistant Installer](https://www.home-assistant.io/installation/macos). Branche le Mac en Ethernet si possible. Le Mac doit rester allumé, session ouverte, sans se mettre en veille.
- **Sur un petit boîtier dédié** : c'est le plus fiable. Voir [les choix possibles](https://www.home-assistant.io/installation/).

Ouvre ensuite `http://homeassistant.local:8123`, crée ton compte et place ta maison sur la carte. Installe la version 2026.12.2 ou plus récente, qui corrige une faille critique.

Dans ta box, donne une **adresse IP fixe** à Home Assistant et à chaque appareil.

## 2. Installer Logis

Les deux fichiers sont sur la [page des versions](https://github.com/TmzVQS/Logis/releases/latest).

**Mac** : ouvre `Logis-mac.zip`, puis glisse `Logis.app` dans Applications. Au premier lancement, fais un clic droit puis « Ouvrir ». Si macOS refuse, va dans Réglages Système › Confidentialité et sécurité › « Ouvrir quand même ».

**iPhone** : installe `Logis.ipa` avec [Sideloadly](https://sideloadly.io) ou [AltStore](https://altstore.io) et ton identifiant Apple. Avec un compte gratuit, il faut renouveler l'app **tous les 7 jours**. AltStore peut le faire seul quand l'iPhone est sur le même Wi-Fi que l'ordinateur. Active ensuite le mode développeur dans Réglages › Confidentialité et sécurité.

Au premier lancement, Logis cherche ton serveur. S'il n'apparaît pas, tape son adresse, par exemple `192.168.1.50`.

## 3. Ajouter les appareils

Dans Logis : **+ › Ajouter un appareil**.

| Appareil | Choix dans Logis | Avant de commencer |
|---|---|---|
| Mi LED Smart Bulb | Ampoule Mi ou Yeelight | Ajoute l'ampoule dans l'app **Yeelight** et active « Contrôle LAN ». Il te faut son adresse IP. |
| Mi Air Purifier 3H | Purificateur ou ventilateur Xiaomi | Ton compte Xiaomi et sa région. |
| Ventilateur Xiaomi | Le même choix | Son modèle est écrit sur l'étiquette ou dans l'app Xiaomi Home. S'il est refusé, passe par « Tout le compte Xiaomi Home ». |
| Robot S10+ | Robot S10+ avec sa carte | Installe d'abord l'extension Dreame Vacuum (étape 4). |

Le mot de passe Xiaomi est envoyé à ton Home Assistant, et Logis ne le garde pas.

## 4. La carte du robot

1. Installe [HACS](https://www.hacs.xyz/docs/use/) dans Home Assistant.
2. Dans HACS, cherche **Dreame Vacuum** et télécharge-la.
3. Redémarre Home Assistant.
4. Dans Logis, ajoute le robot, puis lance un nettoyage complet s'il n'a pas encore de carte.
5. Dans l'onglet Plan, touche « Placer » et glisse chaque appareil à sa place.

## 5. Arrivées et départs

1. Installe [Tailscale](https://tailscale.com) (gratuit) sur Home Assistant (dans ses paramètres, parmi les applications, anciennement « modules complémentaires ») et sur l'iPhone, avec le même compte.
2. Dans Logis › Réglages › Adresses, mets l'adresse Tailscale du serveur, par exemple `http://100.101.102.103:8123`.
3. Active « Signaler mes arrivées et départs », puis autorise la position sur **Toujours**.
4. Laisse Tailscale actif sur l'iPhone.
5. Ne ferme pas Logis en la balayant vers le haut : iOS peut alors cesser de la réveiller.

iOS met parfois quelques minutes à remarquer un passage. Garde un périmètre d'au moins 100 m.

## 6. Présence dans une pièce

Il faut un capteur de présence par pièce, de préférence à ondes millimétriques (« mmWave »), car il voit aussi une personne immobile. Vérifie qu'il est compatible avec Home Assistant, ajoute-le dans Logis, range-le dans sa pièce, puis choisis le modèle « Quand j'entre dans une pièce ».

## En cas de souci

- **Serveur introuvable** : vérifie que l'iPhone est sur le même Wi-Fi et que Logis a accès au réseau local (Réglages › Confidentialité et sécurité › Réseau local).
- **Ampoule « indisponible »** : son adresse IP a changé, ou « Contrôle LAN » est désactivé.
- **Le départ n'éteint rien** : coupe le Wi-Fi de l'iPhone et ouvre Logis. Si elle ne se connecte pas, l'adresse extérieure est mauvaise.
