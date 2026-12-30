<p align="center"><img src="docs/icone.png" width="128" alt="Icône de Logis"></p>
<h1 align="center">Logis</h1>
<p align="center">Ta maison sur iPhone, iPad et Mac, avec Home Assistant.</p>
<p align="center"><a href="https://github.com/TmzVQS/Logis/releases/latest"><b>Télécharger</b></a> · <a href="docs/INSTALLATION.md">Guide d'installation</a></p>

Une app native pour piloter sa maison depuis l'iPhone, l'iPad et le Mac. Elle s'appuie sur [Home Assistant](https://www.home-assistant.io), qui tourne chez toi. Aucun compte Logis, aucune publicité, aucun suivi.

<p><img src="docs/maison.png" alt="Écran Maison" width="260"> <img src="docs/plan.png" alt="Plan de la maison" width="260"> <img src="docs/energie.png" alt="Consommation de la semaine" width="260"></p>
<p><img src="docs/scenarios.png" alt="Liste des scénarios" width="260"> <img src="docs/editeur.png" alt="Éditeur de scénario" width="260"> <img src="docs/air.png" alt="Qualité de l'air" width="260"></p>
<p><img src="docs/mac.png" alt="Logis sur Mac" width="800"></p>

<p><img src="docs/robot.png" alt="Fiche du robot" width="260"> <img src="docs/carte.png" alt="Modifier la carte du robot" width="260"> <img src="docs/entretien.png" alt="Entretien des appareils" width="260"> <img src="docs/sauvegardes.png" alt="Sauvegardes" width="260"></p>
<p><img src="docs/mise-en-route.png" alt="Assistant de mise en route" width="260"> <img src="docs/mises-a-jour.png" alt="Mises à jour de Home Assistant" width="260"></p>

*Captures faites avec la maison de démonstration.*

## Ce que ça fait

- **Appareils** : lampes (intensité, couleur, blanc), ventilateurs, purificateurs, robots aspirateurs, prises, chauffage, volets, vannes, serrures, alarmes, caméras, enceintes, humidificateurs, tondeuses et capteurs. Chaque genre a ses commandes. Les réglages rares sont rangés dans « Avancé ».
- **Entretien** : l'usure des filtres et des brosses au même endroit, avec la remise à zéro du compteur quand tu remplaces une pièce.
- **Plan** : la carte du robot devient le plan de la maison. Touche une pièce pour voir ses appareils ou la faire nettoyer.
- **Robot** : nombre de passages, aspiration et eau pour chaque pièce, ordre des pièces, nettoyage d'un endroit précis, historique et télécommande. « Modifier la carte » sert à renommer, réunir ou couper des pièces, à interdire des zones et à refaire la carte. Ces fonctions demandent un robot pris en charge par l'extension Dreame Vacuum.
- **Scénarios** : heure, soleil, arrivée, départ, périmètre, pièce occupée, qualité de l'air. Ils tournent sur ton serveur, même app fermée.
- **Énergie** : consommation et coût par appareil, par jour, semaine, mois et année.
- **Air** : particules fines, humidité, température, et l'état du filtre.
- **Ajout d'appareils** : toutes les marques prises en charge par Home Assistant.
- **Sauvegardes** : chaque nuit si tu le veux, avec une copie sur le Mac. Une sauvegarde remet toute la maison sur un serveur neuf.
- **Personnes** : invite quelqu'un avec un QR code, choisis ses droits, retire-le quand tu veux.
- **Alertes** : fumée, gaz, fuite d'eau, alarme, air pollué, robot bloqué, batterie faible, pièce usée, serveur arrêté. Elles partent de l'app, sans serveur à nous.
- **Un autre appareil à toi** : il se connecte en scannant un code, sans taper d'adresse ni de mot de passe.
- **Serveur** : Logis installe Home Assistant sur ton Mac, règle le compte et la maison, puis propose ses mises à jour, avec une sauvegarde avant.
- **Extensions et accès de l'extérieur** : Dreame Vacuum, Xiaomi Home et Tailscale s'installent depuis l'app.
- **Siri et Raccourcis**, et un accès rapide dans la barre des menus du Mac.

## À savoir

- **L'énergie est estimée** pour les appareils sans compteur, à partir de leur état. Les valeurs se règlent. Une prise qui mesure la consommation donne un vrai chiffre.
- **Les départs demandent une adresse extérieure** : une fois hors du Wi-Fi, l'iPhone doit pouvoir joindre le serveur (voir le guide, étape 4).
- **La présence dans une pièce demande un capteur** de présence. Le GPS n'est pas assez précis et le robot ne voit pas les gens.
- **Les alertes** arrivent en quelques secondes quand Logis est ouverte sur le Mac. Sur iPhone, iOS choisit quand la réveiller : elles peuvent arriver en retard. Pour un détecteur de fumée, garde une vraie sirène.
- **Essayé avec de vrais appareils** : lampes Yeelight, purificateur, ventilateur et robot Xiaomi avec sa carte, et accès de l'extérieur par Tailscale. Les autres genres sont testés avec les appareils simulés de Home Assistant.
- **Pas de widget ni d'app Apple Watch** : ils demandent un compte développeur Apple payant.
- **Les sauvegardes contiennent tes accès** et ne sont pas chiffrées : ne les partage pas.
- **Connexions vers l'extérieur** : l'app interroge GitHub une fois par jour pour savoir si une nouvelle version existe. Quand tu places ta maison par son adresse, celle-ci est cherchée dans Plans d'Apple.

## Installer

| | Fichier | Il faut |
|---|---|---|
| Mac | [Logis-mac.zip](https://github.com/TmzVQS/Logis/releases/latest/download/Logis-mac.zip) | macOS 15 ou plus récent |
| iPhone, iPad | [Logis.ipa](https://github.com/TmzVQS/Logis/releases/latest/download/Logis.ipa) | iOS 18 ou plus récent, et un outil de signature comme [MacWiFiSigner](https://github.com/TmzVQS/MacWiFiSigner) |

Suis le [guide d'installation](docs/INSTALLATION.md). Sur Mac, Logis se met ensuite à jour seule, après ton accord. Pour voir l'app sans rien installer d'autre, choisis « Essayer avec une maison de démonstration » au premier lancement.

## Construire

Il faut Xcode. `Logis.xcodeproj` est généré par XcodeGen à partir de `project.yml` : modifie ce dernier, puis lance `xcodegen`.

```sh
tools/build.sh mac      # ou ios
tools/test.sh           # tests rapides
TestServer/run.sh start && tools/test.sh server   # tests contre un vrai Home Assistant (podman)
tools/test.sh haos http://adresse:8123            # mise en route d'un Home Assistant OS neuf
tools/package.sh        # dist/Logis-mac.zip et dist/Logis.ipa
```

## Licence et crédits

[GPL-3.0](LICENSE). La consommation estimée des ampoules s'appuie sur les mesures de [Powercalc](https://github.com/bramstroker/homeassistant-powercalc). La création du serveur dans UTM reprend les réglages de l'[installateur officiel](https://github.com/home-assistant/installer) de Home Assistant (Apache 2.0). La carte du robot vient de l'extension [Dreame Vacuum](https://github.com/Tasshack/dreame-vacuum).

Projet indépendant, sans lien avec Xiaomi, Apple ou Home Assistant.
