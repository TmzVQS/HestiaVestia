<p align="center"><img src="docs/icone.png" width="128" alt="Icône de HestiaVestia"></p>
<h1 align="center">HestiaVestia</h1>
<p align="center">Ta maison sur iPhone, iPad et Mac, avec Home Assistant.</p>
<p align="center"><a href="https://github.com/TmzVQS/HestiaVestia/releases/latest"><b>Télécharger</b></a> · <a href="docs/INSTALLATION.md">Guide d'installation</a></p>

Une app native pour piloter sa maison depuis l'iPhone, l'iPad et le Mac. Elle s'appuie sur [Home Assistant](https://www.home-assistant.io), qui tourne chez toi. Aucun compte HestiaVestia, aucune publicité, aucun suivi.

Jusqu'à la version 2.1, l'app s'appelait **Logis** : la mise à jour garde ta connexion, tes scénarios et tes sauvegardes.

<p align="center"><img src="docs/mac.png" alt="HestiaVestia sur Mac" width="800"></p>
<table align="center"><tr>
<td align="center"><img src="docs/maison.png" width="190" alt="La maison"><br><sub>La maison</sub></td>
<td align="center"><img src="docs/plan.png" width="190" alt="Le plan, pièce par pièce"><br><sub>Le plan, pièce par pièce</sub></td>
<td align="center"><img src="docs/robot.png" width="190" alt="Le robot"><br><sub>Le robot</sub></td>
<td align="center"><img src="docs/carte.png" width="190" alt="Modifier sa carte"><br><sub>Modifier sa carte</sub></td>
</tr><tr>
<td align="center"><img src="docs/scenarios.png" width="190" alt="Les scénarios"><br><sub>Les scénarios</sub></td>
<td align="center"><img src="docs/editeur.png" width="190" alt="Créer un scénario"><br><sub>Créer un scénario</sub></td>
<td align="center"><img src="docs/energie.png" width="190" alt="Consommation et coût"><br><sub>Consommation et coût</sub></td>
<td align="center"><img src="docs/air.png" width="190" alt="Qualité de l'air"><br><sub>Qualité de l'air</sub></td>
</tr><tr>
<td align="center"><img src="docs/entretien.png" width="190" alt="Entretien"><br><sub>Entretien</sub></td>
<td align="center"><img src="docs/sauvegardes.png" width="190" alt="Sauvegardes"><br><sub>Sauvegardes</sub></td>
<td align="center"><img src="docs/mise-en-route.png" width="190" alt="Mise en route guidée"><br><sub>Mise en route guidée</sub></td>
<td align="center"><img src="docs/mises-a-jour.png" width="190" alt="Mises à jour"><br><sub>Mises à jour</sub></td>
</tr></table>

*Captures faites avec la maison de démonstration.*

## Ce que ça fait

- **Appareils** : lampes (intensité, couleur, blanc), ventilateurs, purificateurs, robots aspirateurs, prises, chauffage, volets, vannes, serrures, alarmes, caméras, enceintes, humidificateurs, tondeuses et capteurs. Chaque genre a ses commandes. Les réglages rares sont rangés dans « Avancé ».
- **Entretien** : l'usure des filtres et des brosses au même endroit, avec la remise à zéro du compteur quand tu remplaces une pièce.
- **Plan** : la carte du robot devient le plan de la maison. Touche une pièce pour voir ses appareils ou la faire nettoyer. Pince la carte pour l'agrandir (ou utilise la molette sur Mac), puis fais-la glisser.
- **Robot** : nombre de passages, aspiration et eau pour chaque pièce, ordre des pièces, nettoyage d'un endroit précis, historique et télécommande. « Modifier la carte » sert à renommer, réunir ou couper des pièces, à interdire des zones et à refaire la carte. Ces fonctions demandent un robot pris en charge par l'extension Dreame Vacuum.
- **Scénarios** : heure, soleil, arrivée, départ, périmètre, pièce occupée, qualité de l'air. Ils tournent sur ton serveur, même app fermée.
- **Énergie** : consommation et coût par appareil, par jour, semaine, mois et année.
- **Air** : particules fines, humidité, température, et l'état du filtre.
- **Ajout d'appareils** : toutes les marques prises en charge par Home Assistant.
- **Sauvegardes** : chaque nuit si tu le veux, avec une copie sur le Mac. Une sauvegarde remet toute la maison sur un serveur neuf.
- **Personnes** : invite quelqu'un avec un QR code, choisis ses droits, retire-le quand tu veux.
- **Alertes** : fumée, gaz, fuite d'eau, alarme, air pollué, robot bloqué, batterie faible, pièce usée, serveur arrêté. Elles partent de l'app, sans serveur à nous.
- **Un autre appareil à toi** : il se connecte en scannant un code, sans taper d'adresse ni de mot de passe.
- **Serveur** : HestiaVestia installe Home Assistant sur ton Mac, règle le compte et la maison, puis propose ses mises à jour, avec une sauvegarde avant.
- **Extensions et accès de l'extérieur** : Dreame Vacuum, Xiaomi Home et Tailscale (sur le serveur et sur le Mac) s'installent depuis l'app.
- **Widgets** (iPhone et iPad) : lumières, air, robot et quatre appareils à toucher sur l'écran d'accueil. Appui long › **Modifier le widget** pour choisir les appareils et les infos, widget par widget. Volets, serrures et alarmes se choisissent aussi, avec une confirmation. L'essentiel sur l'écran verrouillé ; « Tout éteindre », une ambiance ou un appareil dans le centre de contrôle.
- **Siri et Raccourcis**, et un accès rapide dans la barre des menus du Mac.

## À savoir

- **L'énergie est estimée** pour les appareils sans compteur, à partir de leur état. Les valeurs se règlent. Une prise qui mesure la consommation donne un vrai chiffre.
- **Les départs demandent une adresse extérieure** : une fois hors du Wi-Fi, l'iPhone doit pouvoir joindre le serveur (voir le guide, étape 4).
- **La présence dans une pièce demande un capteur** de présence. Le GPS n'est pas assez précis et le robot ne voit pas les gens.
- **Les alertes** arrivent en quelques secondes quand HestiaVestia est ouverte sur le Mac. Sur iPhone, iOS choisit quand la réveiller : elles peuvent arriver en retard. Pour un détecteur de fumée, garde une vraie sirène.
- **Essayé avec de vrais appareils** : lampes Yeelight, purificateur, ventilateur et robot Xiaomi avec sa carte, et accès de l'extérieur par Tailscale. Les autres genres sont testés avec les appareils simulés de Home Assistant.
- **Le widget se met à jour quand iOS le veut bien**, en général plusieurs fois par heure s'il est souvent à l'écran. L'heure du dernier passage est affichée. Un appui le met à jour tout de suite.
- **Pas d'app Apple Watch** : elle demande un compte développeur Apple payant.
- **Les sauvegardes contiennent tes accès** et ne sont pas chiffrées : ne les partage pas.
- **Connexions vers l'extérieur** : l'app interroge GitHub une fois par jour pour savoir si une nouvelle version existe. Quand tu places ta maison par son adresse, celle-ci est cherchée dans Plans d'Apple.

## Installer

| | Fichier | Il faut |
|---|---|---|
| Mac | [HestiaVestia-mac.zip](https://github.com/TmzVQS/HestiaVestia/releases/latest/download/HestiaVestia-mac.zip) | macOS 15 ou plus récent |
| iPhone, iPad | [HestiaVestia.ipa](https://github.com/TmzVQS/HestiaVestia/releases/latest/download/HestiaVestia.ipa) | iOS 18 ou plus récent, et un outil de signature comme [MacWiFiSigner](https://github.com/TmzVQS/MacWiFiSigner) |

Suis le [guide d'installation](docs/INSTALLATION.md). Sur Mac, HestiaVestia se met ensuite à jour seule, après ton accord. Pour voir l'app sans rien installer d'autre, choisis « Essayer avec une maison de démonstration » au premier lancement.

## Construire

Il faut Xcode. `HestiaVestia.xcodeproj` est généré par XcodeGen à partir de `project.yml` : modifie ce dernier, puis lance `xcodegen`.

```sh
tools/build.sh mac      # ou ios
tools/test.sh           # tests rapides
TestServer/run.sh start && tools/test.sh server   # tests contre un vrai Home Assistant (podman)
tools/test.sh haos http://adresse:8123            # mise en route d'un Home Assistant OS neuf
tools/package.sh        # dist/HestiaVestia-mac.zip et dist/HestiaVestia.ipa
```

## Licence et crédits

[GPL-3.0](LICENSE). La consommation estimée des ampoules s'appuie sur les mesures de [Powercalc](https://github.com/bramstroker/homeassistant-powercalc). La création du serveur dans UTM reprend les réglages de l'[installateur officiel](https://github.com/home-assistant/installer) de Home Assistant (Apache 2.0). La carte du robot vient de l'extension [Dreame Vacuum](https://github.com/Tasshack/dreame-vacuum).

Projet indépendant, sans lien avec Xiaomi, Apple ou Home Assistant.
