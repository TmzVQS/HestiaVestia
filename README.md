<p align="center"><img src="docs/icone.png" width="128" alt="Icône de Logis"></p>
<h1 align="center">Logis</h1>
<p align="center">Ta maison sur iPhone, iPad et Mac, avec Home Assistant.</p>
<p align="center"><a href="https://github.com/TmzVQS/Logis/releases/latest"><b>Télécharger</b></a> · <a href="docs/INSTALLATION.md">Guide d'installation</a></p>

Une app native pour piloter sa maison depuis l'iPhone, l'iPad et le Mac. Elle s'appuie sur [Home Assistant](https://www.home-assistant.io), qui tourne chez toi. Aucun compte Logis, aucune publicité, aucun suivi.

<p><img src="docs/maison.png" alt="Écran Maison" width="260"> <img src="docs/plan.png" alt="Plan de la maison" width="260"> <img src="docs/energie.png" alt="Consommation de la semaine" width="260"></p>
<p><img src="docs/scenarios.png" alt="Liste des scénarios" width="260"> <img src="docs/editeur.png" alt="Éditeur de scénario" width="260"> <img src="docs/air.png" alt="Qualité de l'air" width="260"></p>
<p><img src="docs/mac.png" alt="Logis sur Mac" width="800"></p>

*Captures faites avec la maison de démonstration.*

## Ce que ça fait

- **Appareils** : lampes (intensité, couleur, blanc), ventilateurs, purificateurs, robots aspirateurs, prises, chauffage, volets, serrures et capteurs.
- **Plan** : la carte du robot devient le plan de la maison. Touche une pièce pour voir ses appareils ou la faire nettoyer.
- **Scénarios** : heure, soleil, arrivée, départ, périmètre, pièce occupée, qualité de l'air. Ils tournent sur ton serveur, même app fermée.
- **Énergie** : consommation et coût par appareil, par jour, semaine, mois et année.
- **Air** : particules fines, humidité, température, et l'état du filtre.
- **Ajout d'appareils** : toutes les marques prises en charge par Home Assistant.
- **Siri et Raccourcis**, et un accès rapide dans la barre des menus du Mac.

## À savoir

- **L'énergie est estimée** pour les appareils sans compteur, à partir de leur état. Les valeurs se règlent. Une prise qui mesure la consommation donne un vrai chiffre.
- **Les départs demandent une adresse extérieure** : une fois hors du Wi-Fi, l'iPhone doit pouvoir joindre le serveur (voir le guide, étape 5).
- **La présence dans une pièce demande un capteur** de présence. Le GPS n'est pas assez précis et le robot ne voit pas les gens.
- **Première version** : testée avec un vrai Home Assistant et des appareils simulés, pas encore avec de vrais appareils Xiaomi.

## Installer

| | Fichier | Il faut |
|---|---|---|
| Mac | [Logis-mac.zip](https://github.com/TmzVQS/Logis/releases/latest/download/Logis-mac.zip) | macOS 15 ou plus récent |
| iPhone, iPad | [Logis.ipa](https://github.com/TmzVQS/Logis/releases/latest/download/Logis.ipa) | iOS 18 ou plus récent, et Sideloadly ou AltStore |

Suis le [guide d'installation](docs/INSTALLATION.md). Pour voir l'app sans rien installer d'autre, choisis « Essayer avec une maison de démonstration » au premier lancement.

## Construire

Il faut Xcode et XcodeGen.

```sh
tools/build.sh mac      # ou ios
tools/test.sh           # tests rapides
TestServer/run.sh start && tools/test.sh server   # tests contre un vrai Home Assistant (podman)
tools/package.sh        # dist/Logis.app et dist/Logis.ipa
```

## Licence et crédits

[GPL-3.0](LICENSE). La consommation estimée des ampoules s'appuie sur les mesures de [Powercalc](https://github.com/bramstroker/homeassistant-powercalc). La carte du robot vient de l'extension [Dreame Vacuum](https://github.com/Tasshack/dreame-vacuum).

Projet indépendant, sans lien avec Xiaomi, Apple ou Home Assistant.
